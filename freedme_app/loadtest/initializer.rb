# Mounted ONLY in the isolated load-test container; not an application initializer.
raise 'Not an isolated load-test environment' unless ENV['FREEDME_LOAD_TEST'] == 'isolated-fictional-only'
origin = URI(ENV.fetch('LOADTEST_ORIGIN'))
raise 'Production origin prohibited' if %w[freedme.org www.freedme.org demo.freedme.org analytics.freedme.org].include?(origin.host)
Rails.application.config.hosts = [origin.host, 'localhost', '127.0.0.1', 'web']
Rails.application.config.force_ssl = origin.scheme == 'https'
Rails.application.config.assume_ssl = origin.scheme == 'https'
# Synthetic screening for isolated HTTP upload tests; no real-content safety claim.
Rails.application.config.to_prepare do
  EquipmentMedia::Moderation.define_singleton_method(:check) do |_path, _account|
    {state: 'accepted', message: 'ISOLATED LOAD TEST: synthetic screening only', equipment_category: 'recognized'}
  end
end
