require "test_helper"

class AppListTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  def app_names
    BillingPlatform::AppList.for(Platform.find("lk")).map(&:name)
  end

  test "asks the platform once, then again after a few minutes" do
    request = stub_apps("Content")
    2.times { assert_equal %w[Content], app_names }
    assert_requested(request, times: 1)

    stub_apps("Content", "Games")
    travel(6.minutes) { assert_equal %w[Content Games], app_names }
  end

  test "keeps the last known apps when the platform does not answer" do
    stub_apps("Content")
    app_names
    stub_request(:get, "#{LK}/apps").to_raise(Errno::ECONNREFUSED)

    travel(6.minutes) { assert_equal %w[Content], app_names }
  end

  test "asks again next time when nothing could be loaded" do
    stub_request(:get, "#{LK}/apps").to_return(status: 401, body: "{}")
    assert_empty app_names

    stub_apps("Content")
    assert_equal %w[Content], app_names
  end
end
