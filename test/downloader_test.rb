require "test_helper"

class DownloaderTest < Minitest::Test
  include Fixtures
  JPEG = "\xFF\xD8\xFF\xE0pretend".b

  def setup
    @root = Dir.mktmpdir
    store.save(record(id: 1, dc_identifier: [ "ndha:IE337785" ]))
  end

  def teardown = FileUtils.remove_entry(@root)

  def http = @http ||= FakeHttp.new { |url| url.end_with?("/manifest") ? response(fixture("manifest.json")) : response(JPEG, type: "image/jpeg") }

  def download(http, **options)
    NzArchivalPhotos::Downloader.new(store: store, root: @root, iiif: NzArchivalPhotos::Iiif.new(http: http), log: StringIO.new).call(store.search({}), **options)
  end

  def test_downloads_at_the_asked_width_and_records_it
    assert_equal 1, download(http, width: 2048)
    assert_equal "https://ndhadeliver.natlib.govt.nz:443/iiif/3/IE337785:FL73759217.jp2/full/2048,/0/default.jpg", http.urls.last
    image = store.db.get_first_row("SELECT * FROM images")
    assert_equal [ 5291, 3930, JPEG.bytesize ], image.values_at("full_width", "full_height", "bytes")
    assert_equal JPEG, File.binread(File.join(@root, image["path"]))
    assert_match(/not been evaluated/, store.db.get_first_value("SELECT rights FROM manifests"))
  end

  def test_does_not_download_twice
    download(http)
    assert_equal 0, download(http)
    assert_equal 2, http.urls.size
    assert_empty store.search({}, without_width: 2048)
  end

  def test_never_asks_for_more_than_the_original
    download(http, width: 9000)
    assert_includes http.urls.last, "/full/max/"
  end

  def test_refusals_in_a_row_stop_the_run_and_blame_no_item
    (2..6).each { |id| store.save(record(id: id, dc_identifier: [ "ndha:IE#{id}" ])) }
    wall = FakeHttp.new { response("<html>", type: "text/html") }
    assert_raises(NzArchivalPhotos::Blocked) { download(wall) }
    assert_equal 3, wall.urls.size
    assert_empty Dir.glob("#{@root}/**/*.jpg")
    assert_equal 6, store.search({}, without_width: 2048).size
  end

  def test_one_restricted_item_is_passed_over_and_not_asked_for_again
    store.save(record(id: 2, dc_identifier: [ "ndha:IE403" ], date: [ "1900" ]))
    some = FakeHttp.new { |url| url.include?("IE403") ? response("", status: 403) : http.get(url) }
    assert_equal 1, download(some)
    assert_empty store.search({}, without_width: 2048)
  end

  def test_slowing_down_when_asked
    assert_raises(NzArchivalPhotos::Blocked) { download(FakeHttp.new { response("", status: 429) }) }
  end

  def test_one_missing_item_does_not_stop_the_rest
    store.save(record(id: 2, dc_identifier: [ "ndha:IE404" ], date: [ "1900" ]))
    some = FakeHttp.new { |url| url.include?("IE404") ? response("", status: 404) : http.get(url) }
    assert_equal 1, download(some)
  end
end
