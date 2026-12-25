$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "nz_archival_photos"
require "minitest/autorun"
require "stringio"
require "tmpdir"

module Fixtures
  def fixture(name) = File.read(File.join(__dir__, "fixtures", name))
  def record(name = "turnbull_record.json", **changes) = JSON.parse(fixture(name)).merge(changes.transform_keys(&:to_s))
  def response(body, status: 200, type: "application/json") = NzArchivalPhotos::Http::Response.new(status, body, type)
  def store = @store ||= NzArchivalPhotos::Store.new(":memory:")
end

# Answers from a block and remembers what was asked for.
class FakeHttp
  attr_reader :urls

  def initialize(&answer)
    @answer = answer
    @urls = []
  end

  def get(url, headers = {})
    @urls << url
    @answer.call(url, headers)
  end
end
