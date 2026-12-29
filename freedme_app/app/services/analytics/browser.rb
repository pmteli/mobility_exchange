module Analytics
  # Bind committed requests to the submitting browser, even with multiple devices.
  class Browser < ActiveSupport::CurrentAttributes
    attribute :token
  end
end
