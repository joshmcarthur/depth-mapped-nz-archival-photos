require "json"

module NzArchivalPhotos
  # Walks every record matching `filters`. A search can only be paged so far, so
  # it is cut into ranges of years small enough to read whole.
  #
  # DigitalNZ keeps only the first of several without[...] values and cannot
  # search for "no year". So one exclusion is sent, the rest are applied as
  # records arrive, and undated records are counted but cannot be reached.
  class Crawler
    TURNBULL = {
      "and[content_partner]" => [ "Alexander Turnbull Library" ],
      "and[category]" => [ "Images" ]
    }.freeze
    FREE_TO_USE = { "and[usage]" => [ "Use commercially" ] }.freeze
    NOT_ART = { "without[format]" => [ "Works of art" ] }.freeze
    YEARS = [ 0, 9999 ].freeze

    # `skip_formats`: leave out records whose format contains any of these words.
    def initialize(store:, api: Digitalnz.new, log: $stdout, skip_formats: [])
      @store = store
      @api = api
      @log = log
      @skip_formats = skip_formats
    end

    # Pages are read in random order, so a crawl stopped early is a fair sample
    # of the whole collection. Running again carries on; `max_pages` stops early.
    def call(filters, max_pages: nil, restart: false)
      crawl = JSON.generate([ filters, @skip_formats ])
      @store.db.execute("DELETE FROM pages WHERE crawl = ?", [ crawl ]) if restart
      plan(crawl, filters) if count(crawl).zero?

      tally = Hash.new(0)
      while (max_pages.nil? || tally[:pages] < max_pages) && (page = next_page(crawl))
        read(page, tally)
        done = count(crawl, "AND done = 1")
        @log.puts "#{done}/#{count(crawl)} pages (#{years(page)}): #{tally[:stored]} stored, #{tally[:skipped]} skipped"
      end

      { stored: tally[:stored], skipped: tally[:skipped], pages: tally[:pages], finished: next_page(crawl).nil? }
    end

    private

    def next_page(crawl)
      @store.db.get_first_row("SELECT rowid, * FROM pages WHERE crawl = ? AND done = 0 ORDER BY random() LIMIT 1", [ crawl ])
    end

    def count(crawl, extra = "")
      @store.db.get_first_value("SELECT count(*) FROM pages WHERE crawl = ? #{extra}", [ crawl ])
    end

    def plan(crawl, filters)
      everything = @api.count(filters)
      dated = @api.count(with_years(filters, *YEARS))
      planned = split(filters, *YEARS)
      @store.transaction do
        planned.each do |ranged, total|
          pages = [ (total / Digitalnz::PER_PAGE.to_f).ceil, Digitalnz::MAX_PAGE ].min
          (1..pages).each { |number| @store.insert("pages", crawl: crawl, filters: JSON.generate(ranged), number: number) }
        end
      end
      @log.puts "Planned #{count(crawl)} requests for #{dated} records."
      @log.puts "#{everything - dated} more have no date, so DigitalNZ gives no way to page to them." if everything > dated
    end

    def split(filters, from, to)
      ranged = with_years(filters, from, to)
      total = @api.count(ranged)
      return [] if total.zero?
      return [ [ ranged, total ] ] if total <= Digitalnz::MAX_RESULTS

      if from == to
        @log.puts "WARNING: #{total} records in #{from}, only the first #{Digitalnz::MAX_RESULTS} can be read"
        return [ [ ranged, total ] ]
      end

      middle = (from + to) / 2
      split(filters, from, middle) + split(filters, middle + 1, to)
    end

    def with_years(filters, from, to) = filters.merge("and[year]" => "[#{from} TO #{to}]")

    # Records and progress are saved together, so stopping at any point loses nothing.
    def read(page, tally)
      results = @api.page(JSON.parse(page["filters"]), page["number"]).fetch("results")
      @store.transaction do
        results.each { |record| tally[@store.save(record, skip_formats: @skip_formats)] += 1 }
        @store.db.execute("UPDATE pages SET done = 1 WHERE rowid = ?", [ page["rowid"] ])
      end
      tally[:pages] += 1
    end

    def years(page) = JSON.parse(page["filters"])["and[year]"].delete("[]").sub(" TO ", "-")
  end
end
