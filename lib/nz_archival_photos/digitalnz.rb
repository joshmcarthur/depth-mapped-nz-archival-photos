require "json"
require "uri"

module NzArchivalPhotos
  # DigitalNZ search API. Works without a key; a key raises the shared rate limit.
  class Digitalnz
    URL = "https://api.digitalnz.org/v3/records.json".freeze
    PER_PAGE = 100
    MAX_PAGE = 100 # anonymous searches fail beyond this page
    MAX_RESULTS = PER_PAGE * MAX_PAGE
    RATE_LIMIT_WAIT = 60
    RATE_LIMIT_TRIES = 4

    def initialize(http: Http.new, api_key: ENV["DIGITALNZ_API_KEY"], sleeper: Kernel.method(:sleep))
      @http = http
      @api_key = api_key.to_s.empty? ? nil : api_key
      @sleeper = sleeper
    end

    # Every field DigitalNZ holds, including the atl_* ones.
    def page(filters, number)
      search(filters.merge("page" => number, "per_page" => PER_PAGE, "fields" => "verbose"))
    end

    def count(filters)
      search(filters.merge("per_page" => 0)).fetch("result_count").to_i
    end

    private

    def search(params)
      url = "#{URL}?#{encode(params)}"
      headers = @api_key ? { "Authentication-Token" => @api_key } : {}

      RATE_LIMIT_TRIES.times do |attempt|
        response = @http.get(url, headers)
        case response.status
        when 200 then return JSON.parse(response.body).fetch("search")
        when 403, 429
          @sleeper.call(RATE_LIMIT_WAIT) unless attempt == RATE_LIMIT_TRIES - 1
        else raise Error, "DigitalNZ answered #{response.status} for #{url}"
        end
      end

      raise Blocked, "DigitalNZ is still rate limiting. Run the same command later to carry on."
    rescue JSON::ParserError, KeyError
      raise Blocked, "DigitalNZ sent something other than search results for #{url}"
    end

    # "and[usage]" => ["Modify"] becomes and[usage][]=Modify
    def encode(params)
      pairs = params.flat_map do |key, value|
        value.is_a?(Array) ? value.map { |v| [ "#{key}[]", v ] } : [ [ key, value ] ]
      end
      URI.encode_www_form(pairs)
    end
  end
end
