require "capybara/rails"
require "capybara/rspec"
require "selenium/webdriver"
require "addressable/uri"

# Chrome 158+ rejects Storage.clearDataForOrigin with origin "*", which
# Capybara <= 3.40.0 sends on every reset!, failing all system specs.
# Mirrors the fix on Capybara master (ChromeDriver#clear_browser_data).
# Remove once a Capybara release includes it; the guard makes it a no-op then.
unless Capybara::Selenium::Driver::ChromeDriver.private_method_defined?(:clear_browser_data)
  module Capybara::Selenium::Driver::ChromeDriver
    def reset!
      # Use instance variable directly so we avoid starting the browser just to reset the session
      return unless @browser

      switch_to_window(window_handles.first)
      window_handles.slice(1..).each { |win| close_window(win) }
      return super if chromedriver_version < 73

      timer = Capybara::Helpers.timer(expire_in: 10)
      begin
        origin = current_origin
        clear_storage unless uniform_storage_clear?
        @browser.navigate.to("about:blank")
        wait_for_empty_page(timer)
      rescue *unhandled_alert_errors
        accept_unhandled_reset_alert
        retry
      end

      clear_browser_data(origin)
    end

    private

    def clear_browser_data(origin)
      execute_cdp("Storage.clearDataForOrigin", origin: "*", storageTypes: storage_types_to_clear)
    rescue Selenium::WebDriver::Error::InvalidArgumentError
      # Chrome 158+ rejects the "*" origin, so clear all cookies and the storage of the page being reset
      execute_cdp("Network.clearBrowserCookies")
      return unless origin && clear_all_storage?

      execute_cdp("Storage.clearDataForOrigin", origin: origin, storageTypes: "local_storage")
    end

    def current_origin
      origin = Addressable::URI.parse(current_url)&.origin
      origin if origin&.start_with?("http")
    end
  end
end

Capybara.register_driver :selenium do |app|
  Capybara::Selenium::Driver.new(app, browser: :chrome)
end

Capybara.register_driver :selenium_chrome_headless do |app|
  chrome_flags =  %w[headless disable-gpu window-size=1400,1400]

  if ENV["DOCKER_CONTAINER"]
    chrome_flags.concat(%w[no-sandbox disable-dev-shm-usage])
  end

  options = Selenium::WebDriver::Chrome::Options.new(args: chrome_flags)
  Capybara::Selenium::Driver.new(app, browser: :chrome, options: options)
end

module CapybaraPage
  def page
    Capybara.string(response.body)
  end
end

RSpec.configure do |config|
  config.before(:each, type: :system) do
    driven_by :selenium_chrome_headless
  end

  config.before(:each, :debug, type: :system) do
    driven_by :selenium_chrome
  end

  config.include CapybaraPage, type: :request
end
