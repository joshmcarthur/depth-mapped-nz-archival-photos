require "sqlite3"
require "json"
require "fileutils"

module NzArchivalPhotos
  # The corpus. `records.raw` is the whole DigitalNZ record, untouched; the
  # other columns are copies of parts of it, for searching.
  class Store
    # Many aerials are only called that in the title or description, not the format.
    AERIAL_CAPTION = /\Aaerial (?:view|photograph|of)\b/i

    SCHEMA = <<~SQL
      CREATE TABLE IF NOT EXISTS records (
        id INTEGER PRIMARY KEY,
        ie_ids TEXT NOT NULL,
        title TEXT, description TEXT, creator TEXT,
        display_date TEXT, year INTEGER,
        collection TEXT, formats TEXT, subjects TEXT,
        rights TEXT, usage TEXT, landing_url TEXT,
        raw TEXT NOT NULL,
        crawled_at TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS records_year ON records(year);
      CREATE VIRTUAL TABLE IF NOT EXISTS record_text USING fts5(title, description, creator, collection, subjects, formats);

      -- Records left out (nothing digitised, or an unwanted format). Only the id is kept.
      CREATE TABLE IF NOT EXISTS skipped (id INTEGER PRIMARY KEY, reason TEXT NOT NULL);

      -- Every page a crawl needs, so a stopped crawl knows what is left.
      CREATE TABLE IF NOT EXISTS pages (
        crawl TEXT NOT NULL, filters TEXT NOT NULL, number INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (crawl, filters, number)
      );

      CREATE TABLE IF NOT EXISTS lists (name TEXT PRIMARY KEY, query TEXT NOT NULL);

      CREATE TABLE IF NOT EXISTS manifests (
        ie_id TEXT PRIMARY KEY, rights TEXT, raw TEXT NOT NULL, fetched_at TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS images (
        record_id INTEGER NOT NULL REFERENCES records(id),
        ie_id TEXT NOT NULL, position INTEGER NOT NULL, requested_width TEXT NOT NULL,
        full_width INTEGER, full_height INTEGER,
        url TEXT NOT NULL, path TEXT NOT NULL, bytes INTEGER NOT NULL, downloaded_at TEXT NOT NULL,
        PRIMARY KEY (record_id, ie_id, position, requested_width)
      );
      -- Items the library would not give us, so they are not asked for again.
      CREATE TABLE IF NOT EXISTS refused (record_id INTEGER PRIMARY KEY, reason TEXT NOT NULL);

      CREATE TABLE IF NOT EXISTS scenes (
        record_id INTEGER PRIMARY KEY REFERENCES records(id),
        path TEXT NOT NULL, score REAL NOT NULL, range REAL NOT NULL, invented REAL NOT NULL, made_at TEXT NOT NULL
      );
    SQL

    attr_reader :db

    def initialize(path)
      FileUtils.mkdir_p(File.dirname(path)) unless path == ":memory:"
      @db = SQLite3::Database.new(path)
      @db.results_as_hash = true
      @db.busy_timeout = 5000
      @db.execute_batch(SCHEMA)
      upgrade
    end

    def transaction(&block) = @db.transaction(&block)

    def self.ie_ids(record)
      Array(record["dc_identifier"]).filter_map { |value| value.to_s[/\Andha:(IE\d+)\z/, 1] }.uniq
    end

    # => :stored or :skipped
    def save(record, skip_formats: [])
      ies = self.class.ie_ids(record)
      formats = join(record["format"]).to_s.downcase
      unwanted = skip_formats.find { |word| formats.include?(word.downcase) }
      unwanted ||= "aerial" if skip_formats.include?("aerial") && aerial_caption?(record)
      reason = ies.empty? ? "not digitised" : unwanted
      if reason
        insert("skipped", id: record["id"], reason: reason)
        # An earlier crawl may have kept it.
        @db.execute("DELETE FROM records WHERE id = ?", [ record["id"] ])
        @db.execute("DELETE FROM record_text WHERE rowid = ?", [ record["id"] ])
        return :skipped
      end

      text = {
        title: join(record["title"]), description: join(record["description"]), creator: join(record["creator"]),
        collection: join(record["collection_title"]), subjects: join(record["subject"]), formats: join(record["format"])
      }
      row = text.merge(
        id: record["id"], ie_ids: JSON.generate(ies), display_date: join(record["display_date"]), year: year(record),
        rights: join(record["rights"]), usage: join(record["usage"]), landing_url: join(record["landing_url"]),
        raw: JSON.generate(record), crawled_at: now
      )
      insert("records", row)
      @db.execute("DELETE FROM record_text WHERE rowid = ?", [ record["id"] ])
      insert("record_text", text.merge(rowid: record["id"]))
      :stored
    end

    # Query keys: text, from, to, format, not_format, usage. All optional.
    def search(query, limit: nil, shuffle: false, without_width: nil)
      where, binds = conditions(query)
      if without_width
        where << "NOT EXISTS (SELECT 1 FROM images i WHERE i.record_id = r.id AND i.requested_width = ?)"
        where << "r.id NOT IN (SELECT record_id FROM refused)"
        binds << without_width.to_s
      end
      sql = +"SELECT r.* FROM records r#{where_sql(where)} ORDER BY #{shuffle ? "random()" : "r.year, r.id"}"
      if limit
        sql << " LIMIT ?"
        binds << limit
      end
      @db.execute(sql, binds)
    end

    def count(query = {})
      where, binds = conditions(query)
      @db.get_first_value("SELECT count(*) FROM records r#{where_sql(where)}", binds)
    end

    def save_list(name, query)
      @db.execute("INSERT OR REPLACE INTO lists (name, query) VALUES (?, ?)", [ name, JSON.generate(query) ])
    end

    def list(name)
      row = @db.get_first_row("SELECT query FROM lists WHERE name = ?", [ name ])
      raise Error, "No list called #{name.inspect}" unless row

      JSON.parse(row["query"], symbolize_names: true)
    end

    def lists = @db.execute("SELECT * FROM lists ORDER BY name")

    def insert(table, row)
      @db.execute("INSERT OR REPLACE INTO #{table} (#{row.keys.join(", ")}) VALUES (#{([ "?" ] * row.size).join(", ")})", row.values)
    end

    def now = Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")

    private

    # Databases made by the first version: skipped had no reason, progress was kept by slice.
    def upgrade
      columns = @db.execute("PRAGMA table_info(skipped)").map { |column| column["name"] }
      @db.execute("ALTER TABLE skipped ADD COLUMN reason TEXT NOT NULL DEFAULT 'not digitised'") unless columns.include?("reason")
      @db.execute("DROP TABLE IF EXISTS slices")
    end

    def aerial_caption?(record)
      record.values_at("title", "description").any? { |value| join(value).to_s.match?(AERIAL_CAPTION) }
    end

    def join(value) = value.is_a?(Array) ? value.join("; ") : value

    # The structured date first; "[ca 1908-1912]" style text only as a fallback.
    def year(record)
      [ record["date"], record["display_date"] ].each do |value|
        found = Array(value).filter_map { |v| v.to_s[/(?<!\d)\d{4}(?!\d)/]&.to_i }.min
        return found if found
      end
      nil
    end

    def conditions(query)
      where = []
      binds = []
      add = ->(sql, value) { where << sql; binds << value }

      add.("r.id IN (SELECT rowid FROM record_text WHERE record_text MATCH ?)", phrase(query[:text])) if query[:text]
      add.("r.year >= ?", query[:from]) if query[:from]
      add.("r.year <= ?", query[:to]) if query[:to]
      add.("coalesce(r.formats, '') LIKE '%' || ? || '%'", query[:format]) if query[:format]
      add.("coalesce(r.formats, '') NOT LIKE '%' || ? || '%'", query[:not_format]) if query[:not_format]
      add.("coalesce(r.usage, '') LIKE '%' || ? || '%'", query[:usage]) if query[:usage]
      [ where, binds ]
    end

    def where_sql(where) = where.empty? ? "" : " WHERE #{where.join(" AND ")}"

    # Every word must appear; quoting keeps FTS operators and punctuation literal.
    def phrase(text) = text.split.map { |word| %("#{word.gsub('"', '""')}") }.join(" ")
  end
end
