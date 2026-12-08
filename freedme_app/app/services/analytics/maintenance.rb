module Analytics
  module Maintenance
    def self.run!
      AnalyticsEvent.where('occurred_at < ?', 90.days.ago).delete_all
      # Keep visitor mappings while events exist, so account erasure can locate data.
      AnalyticsVisitor.where(external_data: false).where('last_seen_at < ?', 90.days.ago).where.not(id: AnalyticsEvent.select(:analytics_visitor_id)).delete_all
      # External mappings survive outages until remote erasure can be verified.
      AnalyticsVisitor.where(external_data: true).where('last_seen_at < ?', 90.days.ago).find_each do |visitor|
        visitor.with_lock do
          next unless ENV['MATOMO_NO_PERSONAL_BACKUPS'] == 'true'
          Matomo.new.erase(visitor)
          visitor.destroy!
        end
      end
      return unless Configuration.enabled? && ENV['MATOMO_DELIVERY_ENABLED'] == 'true'
      AnalyticsEvent.where(delivery_status: 'pending').order(:occurred_at).limit(100).each do |event|
        visitor = event.analytics_visitor
        claimed = visitor.with_lock do
          event.reload
          next false unless event.delivery_status == 'pending'
          unless visitor.consented
            event.update!(delivery_status: 'suppressed')
            next false
          end
          event.update!(delivery_status: 'unknown', attempted_at: Time.current)
          visitor.update!(external_data: true)
          true
        end
        next unless claimed
        visitor.with_lock do
          next unless visitor.consented && AnalyticsEvent.exists?(event.id)
          begin
            Matomo.new.track(event, visitor)
            event.update!(delivery_status: 'sent')
          rescue StandardError => error
            Rails.logger.warn("Analytics delivery unknown: #{error.class.name}")
          end
        end
      end
    end
    def self.erase_account!(account_id)
      AnalyticsVisitor.where(account_id: account_id).order(:id).each do |visitor|
        visitor.with_lock do
          if visitor.external_data
            raise Matomo::Error, 'Confirm external analytics backups are absent or purged before account erasure' unless ENV['MATOMO_NO_PERSONAL_BACKUPS'] == 'true'
            Matomo.new.erase(visitor)
          end
          visitor.destroy! # FK cascade deletes local events, including pending ones.
        end
      end
    end
  end
end
