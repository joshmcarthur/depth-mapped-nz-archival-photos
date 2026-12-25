require "json"

module NzArchivalPhotos
  # The National Library's IIIF service: a manifest lists an item's images.
  class Iiif
    BASE = "https://ndhadeliver.natlib.govt.nz/delivery/iiif/presentation/3".freeze
    Image = Struct.new(:position, :file_id, :width, :height, :service) do
      # IIIF refuses to enlarge, so ask for "max" when the original is smaller.
      def url(requested)
        size = requested == "max" || (width && width <= requested.to_i) ? "max" : "#{requested},"
        "#{service}/full/#{size}/0/default.jpg"
      end
    end

    def initialize(http: Http.new)
      @http = http
    end

    # => the manifest as text, checked to be a manifest
    def manifest(ie_id)
      response = @http.get("#{BASE}/#{ie_id}/manifest")
      check!(response, "manifest #{ie_id}")
      raise Error, "#{ie_id} has no usable manifest" unless JSON.parse(response.body)["type"] == "Manifest"

      response.body
    rescue JSON::ParserError
      raise Refused, "the library sent a web page instead of the manifest for #{ie_id}"
    end

    def jpeg(url)
      response = @http.get(url)
      check!(response, url)
      body = response.body.b
      return body if body.start_with?("\xFF\xD8".b)

      raise Refused, "the library sent #{response.content_type} instead of a JPEG for #{url}"
    end

    def self.images(manifest_json)
      Array(JSON.parse(manifest_json)["items"]).each_with_index.filter_map do |canvas, index|
        body = canvas.dig("items", 0, "items", 0, "body")
        next unless body.is_a?(Hash) && body["type"] == "Image" && body["id"].to_s.include?("/full/")

        service = body["id"].split("/full/").first
        Image.new(index + 1, service[/FL\d+/], canvas["width"], canvas["height"], service)
      end
    end

    def self.rights(manifest_json)
      JSON.parse(manifest_json).dig("requiredStatement", "value")&.values&.flatten&.join(" ")&.gsub(/\s+/, " ")&.strip
    end

    private

    def check!(response, what)
      case response.status
      when 200 then nil
      when 401, 403 then raise Refused, "the library refused #{what} (#{response.status})"
      when 429, 503 then raise Blocked, "The library asked us to slow down (#{response.status}). Stopping."
      else raise Error, "#{response.status} for #{what}"
      end
    end
  end
end
