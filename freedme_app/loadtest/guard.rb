# NFR001/NFR004: this helper is never loaded by the deployed application.
require 'uri'
module LoadTestGuard
  def self.check!
    abort 'Explicit isolated load-test mode required' unless ENV['FREEDME_LOAD_TEST'] == 'isolated-fictional-only'
    db = ActiveRecord::Base.connection_db_config.configuration_hash
    abort 'Dedicated loadtest-db database required' unless db[:host] == 'loadtest-db' && db[:database] == 'freedme_hosted_demo'
    abort 'Live integrations must be disabled' unless ENV['SMS_PROVIDER'] == 'simulated' && ENV['EMAIL_PROVIDER'] == 'test' &&
      %w[TEXTRACT_ENABLED REKOGNITION_ENABLED ANALYTICS_ENABLED PHOTO_BACKGROUND_ENABLED].all? { |key| ENV[key] != 'true' }
    abort 'Live credentials must not be present' if ENV.keys.any? { |key| key.match?(/\A(?:TWILIO_|SES_SMTP_|AWS_ACCESS_KEY|AWS_SECRET_ACCESS|AWS_SESSION_TOKEN|MATOMO_TOKEN)/) && ENV[key].to_s != '' }
    abort 'Only synthetic accounts may exist' if Account.where.not("display_name LIKE 'Load Test %'").exists?
  end
end
