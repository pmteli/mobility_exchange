namespace :analytics do
  desc 'Purge expired analytics and deliver pending events (explicit configuration required)'
  task maintain: :environment do
    Analytics::Maintenance.run!
  end
end
