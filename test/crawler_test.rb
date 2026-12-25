require "test_helper"

class CrawlerTest < Minitest::Test
  include Fixtures

  # Stands in for DigitalNZ, with its year ranges and page limit.
  class FakeApi
    attr_reader :pages

    def initialize(records)
      @records = records
      @pages = 0
    end

    def matching(filters)
      return @records unless filters["and[year]"]

      from, to = filters["and[year]"].scan(/\d+/).map(&:to_i)
      @records.select { |r| r["year"]&.to_i&.between?(from, to) }
    end

    def count(filters) = matching(filters).size

    def page(filters, number)
      raise "beyond the page limit" if number > NzArchivalPhotos::Digitalnz::MAX_PAGE

      @pages += 1
      { "results" => matching(filters).each_slice(100).to_a[number - 1] || [] }
    end
  end

  def make(count, start, year)
    Array.new(count) do |i|
      { "id" => start + i, "title" => "x", "dc_identifier" => [ "ndha:IE#{start + i}" ], "year" => year }
    end
  end

  def crawl(api, skip_formats: [], **options)
    NzArchivalPhotos::Crawler.new(store: store, api: api, log: @log = StringIO.new, skip_formats: skip_formats).call({}, **options)
  end

  def test_reads_every_dated_record_past_the_page_limit_and_reports_the_rest
    api = FakeApi.new(make(7_000, 1, "1955") + make(6_000, 10_001, "1956") + make(150, 20_001, "1890") + make(30, 30_001, nil))
    result = crawl(api)
    assert_equal 13_150, store.count
    assert_match(/^30 more have no date/, @log.string)
    assert result[:finished]
  end

  def test_skips_unwanted_formats
    records = make(3, 1, "1955")
    records[0]["format"] = [ "1 b&w original negative(s)", "Aerial photographs" ]
    records[1]["format"] = [ "Aerial views" ]
    assert_equal 2, crawl(FakeApi.new(records), skip_formats: [ "aerial" ])[:skipped]
    assert_equal [ 3 ], store.search({}).map { |r| r["id"] }
  end

  def test_stops_early_and_carries_on
    api = FakeApi.new(make(500, 1, "1955"))
    refute crawl(api, max_pages: 2)[:finished]
    assert_equal 200, store.count
    assert crawl(api)[:finished]
    assert_equal 500, store.count
    assert_equal 5, api.pages
    crawl(api)
    assert_equal 5, api.pages, "a finished crawl asks for nothing"
  end

  def test_reads_pages_in_random_order
    api = FakeApi.new(make(5_000, 1, "1955"))
    seen = []
    api.define_singleton_method(:page) { |f, n| seen << n; super(f, n) }
    crawl(api)
    assert_equal (1..50).to_a, seen.sort
    refute_equal seen.sort, seen
  end

  def test_a_failure_part_way_loses_no_pages
    api = FakeApi.new(make(300, 1, "1955"))
    calls = 0
    api.define_singleton_method(:page) { |f, n| (calls += 1) == 2 ? raise(NzArchivalPhotos::Blocked, "no") : super(f, n) }
    assert_raises(NzArchivalPhotos::Blocked) { crawl(api) }
    crawl(api)
    assert_equal 300, store.count
  end
end
