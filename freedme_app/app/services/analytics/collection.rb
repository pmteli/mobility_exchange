module Analytics
  # No free text, URLs, entity IDs, IPs or raw user agents enter the event store.
  module Collection
    PAGES = %w[home equipment equipment_details donate edit_equipment request identity_review transaction activity how_it_works resources sign_in register my_account].freeze
    CLIENT_EVENTS = %w[page_view engagement equipment_camera_selected equipment_file_selected identity_camera_selected identity_file_selected].freeze
    SERVER_EVENTS = %w[listing_submitted listing_approved request_submitted offer_made item_reserved pickup_agreed handoff_confirmed loan_returned request_cancelled identity_confirmed identity_reused photo_accepted photo_unrecognized photo_rejected photo_upload_failed scan_failed].freeze
    def self.capture(visitor, name, page:, key:, user_agent: '', seconds: 0)
      return unless Configuration.enabled? && visitor && (CLIENT_EVENTS + SERVER_EVENTS).include?(name) && PAGES.include?(page)
      visitor.with_lock do
        return unless visitor.consented
        visitor.update!(last_seen_at: Time.current)
        AnalyticsEvent.create_or_find_by!(dedup_key: Digest::SHA256.hexdigest("#{visitor.id}:#{key}")) do |event|
          event.assign_attributes(analytics_visitor_id: visitor.id, name: name, page: page, occurred_at: Time.current,
            active_seconds: name == 'engagement' ? seconds.to_i.clamp(0, 30) : 0, **device(user_agent))
        end
      end
    rescue StandardError => error
      Rails.logger.warn("Analytics capture skipped: #{error.class.name}")
      nil
    end
    def self.for_account(account_id, name, key:)
      return unless Configuration.enabled? && account_id
      return if AccountRole.where(account_id: account_id, role: %w[moderator administrator]).exists?
      visitor = AnalyticsVisitor.where(account_id: account_id, consented: true).where('last_seen_at > ?', 90.days.ago).order(last_seen_at: :desc).first
      capture(visitor, name, page: 'activity', key: key)
    rescue StandardError => error
      Rails.logger.warn("Analytics outcome skipped: #{error.class.name}")
    end
    def self.device(ua)
      ua = ua.to_s[0, 512]
      {device: ua.match?(/iPad|Tablet/i) ? 'tablet' : ua.match?(/Mobile|Android|iPhone/i) ? 'mobile' : ua.empty? ? 'unknown' : 'desktop',
       browser: ua.match?(/Edg/) ? 'Edge' : ua.match?(/Firefox|FxiOS/) ? 'Firefox' : ua.match?(/Chrome|CriOS/) ? 'Chrome' : ua.match?(/Safari/) ? 'Safari' : 'unknown',
       platform: ua.match?(/iPhone|iPad/) ? 'iOS' : ua.match?(/Android/) ? 'Android' : ua.match?(/Windows/) ? 'Windows' : ua.match?(/Macintosh/) ? 'macOS' : ua.match?(/Linux/) ? 'Linux' : 'unknown'}
    end
  end
end
