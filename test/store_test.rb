require "test_helper"

class StoreTest < Minitest::Test
  include Fixtures

  def test_keeps_the_whole_record
    assert_equal :stored, store.save(record)
    row = store.search({}).first
    assert_equal record, JSON.parse(row["raw"])
    assert_equal [ 1951, '["IE7268944"]' ], row.values_at("year", "ie_ids")
  end

  def test_skips_records_without_an_ndha_id
    assert_equal :skipped, store.save(record("flickr_record.json"))
    assert_equal 0, store.count
    assert_equal 1, store.db.get_first_value("SELECT count(*) FROM skipped")
  end

  def test_skips_aerials_named_only_in_the_caption_and_drops_an_earlier_copy
    plain = { format: [ "Glass negative" ], description: "Taken by Whites Aviation." }
    store.save(record(**plain, id: 1, title: "Aerial view of Gisborne"))
    skip = [ "aerial" ]

    assert_equal :skipped, store.save(record(**plain, id: 1, title: "Aerial view of Gisborne"), skip_formats: skip)
    assert_equal :skipped, store.save(record(**plain, id: 2, title: "Napier", description: "Aerial photograph taken by Whites Aviation."), skip_formats: skip)
    assert_equal :stored, store.save(record(**plain, id: 3, title: "Refilling aerial topdressing bucket"), skip_formats: skip)
    assert_equal [ 3 ], store.search({}).map { |r| r["id"] }
    assert_equal 0, store.count(text: "gisborne")
  end

  def test_saving_twice_updates_rather_than_duplicates
    store.save(record)
    store.save(record(title: "Renamed"))
    assert_equal 1, store.count
    assert_equal 1, store.count(text: "renamed")
    assert_equal 0, store.count(text: "Puketutu Region")
  end

  def test_filters
    store.save(record)
    store.save(record(id: 2, title: "Lambton Quay", date: [ "1927-01-01T12:00:00.000Z" ], format: [ "Glass negative" ]))
    store.save(record(id: 3, title: "Undated", date: [], display_date: nil, format: []))
    ids = ->(query) { store.search(query).map { |r| r["id"] }.sort }
    assert_equal [ 2 ], ids.(from: 1920, to: 1940)
    assert_equal [ 2, 3 ], ids.(not_format: "Aerial")
    assert_equal [ 2 ], ids.(text: "quay lambton")
    assert_equal [], ids.(text: %(quay" OR "undated))
  end

  def test_year_falls_back_to_the_display_date
    store.save(record(date: [], display_date: "[ca 1908-1912]"))
    assert_equal 1908, store.search({}).first["year"]
  end

  def test_upgrades_a_database_from_the_first_version
    Dir.mktmpdir do |dir|
      path = File.join(dir, "corpus.sqlite3")
      old = SQLite3::Database.new(path)
      old.execute_batch("CREATE TABLE skipped (id INTEGER PRIMARY KEY); INSERT INTO skipped VALUES (7); CREATE TABLE slices (crawl TEXT);")
      old.close
      upgraded = NzArchivalPhotos::Store.new(path)
      upgraded.save(record("flickr_record.json"))
      assert_equal [ "not digitised", "not digitised" ], upgraded.db.execute("SELECT reason FROM skipped").map { |r| r["reason"] }
    end
  end

  def test_lists_are_saved_searches
    store.save(record)
    store.save_list("islands", { text: "island" })
    assert_equal 1, store.count(store.list("islands"))
    assert_raises(NzArchivalPhotos::Error) { store.list("nope") }
  end
end
