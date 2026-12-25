require "json"
require "fileutils"

module NzArchivalPhotos
  class Downloader
    # A restricted item is refused on its own. Several in a row means it is us.
    MAX_REFUSALS = 3

    def initialize(store:, root:, iiif: Iiif.new, log: $stdout)
      @store = store
      @root = root
      @iiif = iiif
      @log = log
    end

    # One bad record is reported and passed over; being blocked stops the run.
    def call(records, width: 2048, all_pages: false)
      saved = 0
      refusals = {}
      records.each do |record|
        JSON.parse(record["ie_ids"]).each do |ie_id|
          images = Iiif.images(manifest(ie_id))
          @log.puts "#{record["id"]}: no images in #{ie_id}" if images.empty?
          (all_pages ? images : images.first(1)).each do |image|
            saved += 1 if fetch(record, ie_id, image, width.to_s)
          end
        end
        settle(refusals)
      rescue Blocked
        raise
      rescue Refused => e
        @log.puts "#{record["id"]}: #{e.message}"
        refusals[record["id"]] = e.message
        raise Blocked, "#{MAX_REFUSALS} refusals in a row. Stopping: leave it a while before trying again." if refusals.size >= MAX_REFUSALS
      rescue Error => e
        @log.puts "#{record["id"]}: #{e.message}"
      end
      settle(refusals)
      saved
    end

    private

    # The library is still answering, so these refusals were about the items.
    def settle(refusals)
      refusals.each { |id, reason| @store.insert("refused", record_id: id, reason: reason) }
      refusals.clear
    end

    def manifest(ie_id)
      saved = @store.db.get_first_value("SELECT raw FROM manifests WHERE ie_id = ?", [ ie_id ])
      return saved if saved

      @iiif.manifest(ie_id).tap do |raw|
        @store.insert("manifests", ie_id: ie_id, rights: Iiif.rights(raw), raw: raw, fetched_at: @store.now)
      end
    end

    def fetch(record, ie_id, image, width)
      path = File.join("images", record["id"].to_s, "#{ie_id}-#{image.file_id}-#{width}.jpg")
      full_path = File.join(@root, path)
      url = image.url(width)
      return false if File.exist?(full_path) && recorded?(record, ie_id, image, width)

      bytes = @iiif.jpeg(url)
      FileUtils.mkdir_p(File.dirname(full_path))
      File.binwrite("#{full_path}.part", bytes)
      File.rename("#{full_path}.part", full_path)
      @store.insert("images",
        record_id: record["id"], ie_id: ie_id, position: image.position, requested_width: width,
        full_width: image.width, full_height: image.height,
        url: url, path: path, bytes: bytes.bytesize, downloaded_at: @store.now)
      @log.puts "#{path}  (original #{image.width}x#{image.height})  #{record["title"]}"
      true
    end

    def recorded?(record, ie_id, image, width)
      @store.db.get_first_value(
        "SELECT 1 FROM images WHERE record_id = ? AND ie_id = ? AND position = ? AND requested_width = ?",
        [ record["id"], ie_id, image.position, width ])
    end
  end
end
