require "test_helper"
require "rbconfig"

class ParallaxTest < Minitest::Test
  include Fixtures

  # Stands in for build.py: fails record 2, succeeds with the rest.
  FAKE = <<~'RUBY'
    require "json"
    JSON.parse(File.read(ARGV[ARGV.index("--jobs") + 1])).each do |job|
      ok = job["id"] != 2 && File.exist?(job["image"])
      puts JSON.generate(job.merge("ok" => ok, "score" => 0.7, "range" => 0.3, "invented" => 0.2, "error" => "no"))
    end
  RUBY

  def setup
    @root = Dir.mktmpdir
    [ 1, 2, 3 ].each do |id|
      store.save(record(id: id))
      next if id == 3 # never downloaded

      File.write(File.join(@root, "#{id}.jpg"), "x")
      store.insert("images", record_id: id, ie_id: "IE1", position: 1, requested_width: "2048", url: "u", path: "#{id}.jpg", bytes: 1, downloaded_at: "now")
    end
  end

  def teardown = FileUtils.remove_entry(@root)

  def parallax(command = [ RbConfig.ruby, "-e", FAKE, "--" ])
    NzArchivalPhotos::Parallax.new(store: store, root: @root, command: command, log: StringIO.new)
  end

  def test_makes_scenes_from_downloaded_photographs_once
    pairs = parallax.pending({}, limit: 10)
    assert_equal [ 1, 2 ], pairs.map { |record, _| record["id"] }
    assert_equal 1, parallax.call(pairs)
    assert_equal [ 1, 0.7 ], store.db.get_first_row("SELECT record_id, score FROM scenes").values
    assert_equal [ 2 ], parallax.pending({}, limit: 10).map { |record, _| record["id"] }
    assert_equal 2, parallax.pending({}, limit: 10, redo_all: true).size
  end

  def test_the_command_does_not_ask_for_a_download_when_the_scenes_are_already_made
    data = File.join(@root, "data")
    FileUtils.mkdir_p(data)
    FileUtils.cp(File.join(@root, "1.jpg"), data)
    saved = NzArchivalPhotos::Store.new(File.join(data, "corpus.sqlite3"))
    saved.save(record(id: 1))
    saved.insert("images", record_id: 1, ie_id: "IE1", position: 1, requested_width: "2048", url: "u", path: "1.jpg", bytes: 1, downloaded_at: "now")
    saved.insert("scenes", record_id: 1, path: "p", score: 0.7, range: 0.3, invented: 0.2, made_at: "now")
    saved.save_list("all", { from: 0 })

    bin = File.expand_path("../bin/nz-archival-photos", __dir__)
    out, status = Open3.capture2e({ "NZ_ARCHIVAL_PHOTOS_DATA" => data }, RbConfig.ruby, bin, "parallax", "all")
    assert status.success?, out
    assert_match(/already has a scene/, out)
  end

  def test_reads_non_ascii_titles_when_the_shell_has_no_locale
    line = 'STDOUT.write(%({"ok":true,"id":1,"score":0.7,"range":0.3,"invented":0.2,"title":"M\xC4\x81ori"}\n).b)'
    before = Encoding.default_external
    Encoding.default_external = Encoding::US_ASCII
    assert_equal 1, parallax([ RbConfig.ruby, "-e", line, "--" ]).call(parallax.pending({}, limit: 1))
  ensure
    Encoding.default_external = before
  end

  def test_says_when_uv_is_missing
    error = assert_raises(NzArchivalPhotos::Error) { parallax([ "no-such-command" ]).call(parallax.pending({}, limit: 1)) }
    assert_match(/not installed/, error.message)
  end
end
