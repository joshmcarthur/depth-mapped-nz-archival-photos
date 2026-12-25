require "test_helper"

class DigitalnzTest < Minitest::Test
  include Fixtures

  def api(http, key: nil) = NzArchivalPhotos::Digitalnz.new(http: http, api_key: key, sleeper: ->(s) { (@waits ||= []) << s })

  def test_builds_the_query
    http = FakeHttp.new { response('{"search":{"result_count":3,"results":[]}}') }
    api(http).page({ "and[usage]" => [ "Use commercially" ], "text" => "Fell" }, 2)
    query = URI.decode_www_form(URI(http.urls.first).query)
    assert_equal [ [ "and[usage][]", "Use commercially" ], [ "text", "Fell" ], [ "page", "2" ], [ "per_page", "100" ], [ "fields", "verbose" ] ], query
  end

  def test_waits_out_a_rate_limit
    replies = [ response("", status: 403), response('{"search":{"result_count":3}}') ]
    assert_equal 3, api(FakeHttp.new { replies.shift }).count({})
    assert_equal [ 60 ], @waits
  end

  def test_gives_up_when_still_limited
    assert_raises(NzArchivalPhotos::Blocked) { api(FakeHttp.new { response("", status: 403) }).count({}) }
  end

  def test_a_web_page_is_not_results
    assert_raises(NzArchivalPhotos::Blocked) { api(FakeHttp.new { response("<html>") }).count({}) }
  end
end
