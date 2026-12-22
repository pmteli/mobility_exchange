# Authenticate through the real OTP flow inside Rails; no testing endpoint is added.
require_relative 'guard'
require 'action_dispatch/testing/integration'
require 'nokogiri'
LoadTestGuard.check!
path = Rails.root.join('loadtest/generated/dataset.json')
data = JSON.parse(File.read(path))
origin = URI(data.fetch('origin'))
sessions = data.fetch('accounts').map do |id|
  account = Account.find(id)
  client = ActionDispatch::Integration::Session.new(Rails.application)
  client.host! origin.host + (origin.port == origin.default_port ? '' : ":#{origin.port}")
  client.https!(origin.scheme == 'https')
  csrf = -> { Nokogiri::HTML(client.response.body).at_css('meta[name="csrf-token"]')&.[]('content') }
  client.get('/sign-in')
  phone = Journeys::Support.decrypt(AccountContact.find_by!(account_id: id, kind: 'mobile').value_ciphertext)
  client.post('/sign-in', params: {mobile: phone, authenticity_token: csrf.call})
  raise 'Sign-in failed; wait at least one minute between session refresh attempts (normal OTP rate limits apply)' unless client.response.redirect?
  client.follow_redirect!
  message = SimulatedSmsMessage.where(recipient: phone, template_code: 'sign_in_otp').order(created_at: :desc).first!
  code = message.body[/code: (\d+)/, 1] or raise 'Missing simulated OTP'
  client.post('/sign-in/verify', params: {code: code, authenticity_token: csrf.call})
  raise 'OTP failed' unless client.response.redirect?
  client.follow_redirect!
  raise 'Authenticated activity unavailable' unless client.response.status == 200 && client.response.body.include?(account.display_name)
  {account_id: id, cookies: {Rails.application.config.session_options.fetch(:key) => client.cookies[Rails.application.config.session_options.fetch(:key)]}}
end
File.write(Rails.root.join('loadtest/generated/sessions.json'), JSON.pretty_generate(data.merge(sessions: sessions,
  expires_at: 7.hours.from_now.iso8601)), perm: 0600)
# Refresh marker after a container recreation.
File.write(Rails.root.join('public/loadtest-marker.json'), JSON.generate({run: data.fetch('run'), isolated: true}))
puts "Prepared #{sessions.size} private sessions (refresh before each test day)."
