module Analytics
  module Configuration
    def self.enabled?
      ENV['ANALYTICS_ENABLED'] == 'true' && ENV['FREEDME_RECORDING_MODE'] != 'true'
    end
    def self.matomo_url
      url = URI(ENV.fetch('MATOMO_URL'))
      raise ArgumentError, 'Matomo requires an HTTPS origin' unless url.is_a?(URI::HTTPS) && url.host.present? && url.userinfo.nil? && url.query.nil? && url.fragment.nil? && ['', '/'].include?(url.path)
      url.to_s.delete_suffix('/')
    end
  end
end
