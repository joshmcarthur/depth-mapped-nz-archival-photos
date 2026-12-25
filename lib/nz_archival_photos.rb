module NzArchivalPhotos
  class Error < StandardError; end
  # The server refused us, or answered with something other than what we asked for.
  # Always stops the run: never retried around.
  class Blocked < Error; end
  # The server would not give us this one item.
  class Refused < Error; end

  USER_AGENT = "nz-archival-photos (personal research; https://github.com/joshmcarthur)".freeze
end

require_relative "nz_archival_photos/http"
require_relative "nz_archival_photos/store"
require_relative "nz_archival_photos/digitalnz"
require_relative "nz_archival_photos/crawler"
require_relative "nz_archival_photos/iiif"
require_relative "nz_archival_photos/downloader"
require_relative "nz_archival_photos/parallax"
