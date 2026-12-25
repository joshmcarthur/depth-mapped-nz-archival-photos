require "net/http"
require "uri"

module NzArchivalPhotos
  # One request at a time, with a pause before each one.
  class Http
    Response = Struct.new(:status, :body, :content_type)
    MAX_REDIRECTS = 3
    NETWORK_ERRORS = [ Timeout::Error, SocketError, SystemCallError, EOFError, OpenSSL::SSL::SSLError ].freeze

    def initialize(pause: 1.0, sleeper: Kernel.method(:sleep))
      @pause = pause
      @sleeper = sleeper
    end

    def get(url, headers = {})
      uri = URI(url)
      origin = uri.host

      (MAX_REDIRECTS + 1).times do
        response = fetch(uri, headers)
        unless response.is_a?(Net::HTTPRedirection) && response["location"]
          return Response.new(response.code.to_i, response.body.to_s, response["content-type"].to_s)
        end

        uri = URI.join(uri, response["location"])
        headers = {} unless uri.host == origin # never hand an API key to another host
      end

      raise Error, "Too many redirects: #{url}"
    end

    private

    def fetch(uri, headers, tries: 3)
      @sleeper.call(@pause)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 15, read_timeout: 90) do |http|
        http.get(uri.request_uri, { "User-Agent" => USER_AGENT }.merge(headers))
      end
    rescue *NETWORK_ERRORS => e
      tries -= 1
      raise Error, "#{uri.host}: #{e.message}" if tries.zero?

      @sleeper.call(10)
      retry
    end
  end
end
