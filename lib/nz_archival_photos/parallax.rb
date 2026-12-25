require "json"
require "open3"
require "tempfile"

module NzArchivalPhotos
  # Hands downloaded photographs to parallax/build.py and records what comes back.
  class Parallax
    SCRIPT = File.expand_path("../../parallax/build.py", __dir__)
    COMMAND = [ "uv", "run", SCRIPT ].freeze

    def initialize(store:, root:, command: COMMAND, log: $stdout)
      @store = store
      @root = root
      @command = command
      @log = log
    end

    # The largest downloaded first image of each record in the list, skipping any already done.
    def pending(query, limit:, redo_all: false)
      done = @store.db.execute("SELECT record_id FROM scenes").map { |row| row["record_id"] }
      @store.search(query).filter_map { |record|
        next if !redo_all && done.include?(record["id"])

        image = @store.db.get_first_row(<<~SQL, [ record["id"] ])
          SELECT * FROM images WHERE record_id = ? ORDER BY position, bytes DESC LIMIT 1
        SQL
        [ record, image ] if image && File.exist?(File.join(@root, image["path"]))
      }.first(limit)
    end

    def call(pairs)
      return 0 if pairs.empty?

      made = 0
      Tempfile.create([ "nz-archival-photos", ".json" ]) do |file|
        file.write(JSON.generate(pairs.map { |record, image| job(record, image) }))
        file.flush
        args = [ "--jobs", file.path, "--scenes", File.join(@root, "scenes"), "--models", File.join(@root, "models") ]
        Open3.popen2(*@command, *args) do |stdin, stdout, process|
          stdin.close
          stdout.set_encoding(Encoding::UTF_8) # build.py writes UTF-8 whatever the shell's locale
          stdout.each_line { |line| made += 1 if record(JSON.parse(line)) }
          raise Error, "The parallax script failed" unless process.value.success?
        end
      end
      made
    rescue Errno::ENOENT
      raise Error, "#{@command.first} is not installed. See https://docs.astral.sh/uv/"
    end

    private

    def job(record, image)
      { id: record["id"], image: File.expand_path(image["path"], @root), title: record["title"],
        date: record["display_date"], credit: "Alexander Turnbull Library", rights: record["rights"], url: record["landing_url"] }
    end

    def record(result)
      unless result["ok"]
        @log.puts "#{result["id"]}: #{result["error"]}"
        return false
      end

      @store.insert("scenes", record_id: result["id"], path: File.join("scenes", result["id"].to_s),
        score: result["score"], range: result["range"], invented: result["invented"], made_at: @store.now)
      @log.puts "#{result["id"]}  parallax #{result["score"]}  range #{result["range"]}  #{result["title"]}"
      true
    end
  end
end
