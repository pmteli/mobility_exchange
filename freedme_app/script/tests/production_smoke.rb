# Run on an isolated production-mode test DB only. No external service calls.
abort unless Rails.env.production? && Journeys::Support.production? && !Journeys::Support.test_tools?
abort unless ApplicationRecord.connection.select_value("SELECT current_database()") == "freedme_production"
session = ActionDispatch::Integration::Session.new(Rails.application)
session.host! "www.freedme.org"
session.https!
%w[/ /home /equipment /sign-in /register /staff/sign-in /up].each do |path|
  session.get path
  raise "#{path}: #{session.response.status}" unless session.response.status == 200
  raise "Demo content on #{path}" if session.response.body.match?(/LOCAL TEST|test-data|Test account mobile|design-preview|fictional image/i)
end
%w[/test-data /design-preview /design-decisions /journeys/index.html /reviewer-demo.html].each do |path|
  session.get path
  raise "#{path} exposed" unless session.response.status == 404
end
%w[/activity /donate].each do |path|
  session.get path
  raise "#{path} should require login" unless session.response.redirect? && URI(session.response.location).path == "/sign-in"
end
puts "Production web smoke checks passed"
