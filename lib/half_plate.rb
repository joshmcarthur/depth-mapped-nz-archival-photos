module HalfPlate
  class Error < StandardError; end
  # The server refused us, or answered with something other than what we asked for.
  # Always stops the run: never retried around.
  class Blocked < Error; end
  # The server would not give us this one item.
  class Refused < Error; end

  USER_AGENT = "half-plate (personal research; https://github.com/joshmcarthur)".freeze
end

require_relative "half_plate/http"
require_relative "half_plate/store"
require_relative "half_plate/digitalnz"
require_relative "half_plate/crawler"
require_relative "half_plate/iiif"
require_relative "half_plate/downloader"
require_relative "half_plate/parallax"
