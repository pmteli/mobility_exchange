# FR036, NFR003. Rails production is also used by the isolated hosted demo.
require "uri"
config = Rails.application.config
config.x.hosted_demo = ENV["FREEDME_HOSTED_DEMO"] == "true"
config.x.production_workflows = ENV["FREEDME_PRODUCTION"] == "true"

if ENV["DATABASE_URL"].present? && URI(ENV["DATABASE_URL"]).path == "/freedme_production" && !config.x.production_workflows
  abort "The production database requires FREEDME_PRODUCTION=true"
end

if config.x.production_workflows
  if %w[public/journeys public/reviewer-demo.html public/simulation db/seeds/journeys.rb].any? { |file| Rails.root.join(file).exist? }
    abort "Production requires a clean build without demo files. Use deploy/production/build.sh"
  end
  abort "Production workflows require Rails production" unless Rails.env.production?
  abort "Production cannot enable demo or fixture settings" if config.x.hosted_demo ||
    ENV["SEED_JOURNEYS"] == "1" || ENV["FREEDME_RECORDING_MODE"] == "true"
  database = URI(ENV.fetch("DATABASE_URL"))
  abort "Production requires its own database" unless database.path == "/freedme_production" &&
    database.scheme.in?(%w[postgres postgresql]) && database.query.nil?
  abort "Production cannot simulate SMS" unless ENV["SMS_PROVIDER"].in?([nil, "twilio"])
  config.hosts = %w[freedme.org www.freedme.org localhost 127.0.0.1]
elsif config.x.hosted_demo
  abort "Hosted demo requires its own database" unless URI(ENV.fetch("DATABASE_URL")).path == "/freedme_hosted_demo"
  config.hosts = %w[demo.freedme.org www.freedme.org localhost 127.0.0.1]
end
config.action_dispatch.cookies_same_site_protection = :lax if config.x.production_workflows || config.x.hosted_demo
