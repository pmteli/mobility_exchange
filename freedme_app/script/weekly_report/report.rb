require "open3"
require_relative "cumulative"

class WeeklyActivityMailer < ActionMailer::Base
  def report(address, date, period, workbook)
    attachments["FreeDME-weekly-#{date}.xlsx"] = {
      mime_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", content: workbook
    }
    mail(to: address, from: ENV.fetch("MODERATOR_EMAIL_FROM", "FreeDME <info@mobilityexchange.org>"),
      subject: "FreeDME weekly activity • Week ending #{date}") do |format|
      format.text { render plain: "FreeDME weekly activity\n#{period}\n\nThe attached Excel report includes weekly and cumulative dashboards, sign-ups, equipment activity, click counts, search results and pickup charts. Please keep it within the moderator and administrator team." }
    end
  end
end

class WeeklyActivityReport
  ZONE = ActiveSupport::TimeZone["America/Los_Angeles"]
  attr_reader :finish, :start

  def initialize(now = Time.current)
    local = now.in_time_zone(ZONE)
    sunday = local.to_date - local.wday
    @finish = ZONE.local(sunday.year, sunday.month, sunday.day, 20)
    @finish -= 1.week if local < @finish
    @start = @finish - 1.week
  end

  def period
    "#{start.strftime('%b %-d, %Y %l %p %Z')} to #{finish.strftime('%b %-d, %Y %l %p %Z')} (end excluded)"
  end

  def rows
    sql = File.read(File.join(__dir__, "activity.sql"))
    query = Account.sanitize_sql_array([sql, {start_at: start.utc, end_at: finish.utc}])
    Account.connection.select_rows(query).map do |stamp, *rest|
      [serial_time(stamp), *rest]
    end
  end

  def serial_time(stamp)
      local = stamp.in_time_zone(ZONE)
      # Excel stores local dates as days since 1899-12-30, without a time zone.
      serial = (local.to_date - Date.new(1899, 12, 30)).to_i + local.seconds_since_midnight.floor / 86400.0
      serial
  end

  # FR017, NFR004. Only aggregated visits and public filter labels leave Rails.
  def analytics
    events = AnalyticsEvent.where(occurred_at: start.utc...finish.utc)
    searches = events.where(name: 'catalog_search').order(:occurred_at, :id).pluck(:occurred_at, :search_details).map do |stamp, d|
      results = d.fetch('results').map { |category, offer, count| "#{category} (#{offer}) × #{count}" }
      [serial_time(stamp), d.fetch('category'), d.fetch('offer').capitalize, d['keyword'] ? 'Yes' : 'No',
       d.fetch('total'), results.join(', ').presence || 'No matches']
    end
    # Evaluate inactivity at the scheduled cutoff even when systemd catches up later.
    visits = events.where.not(visit_key: nil).group(:visit_key).select(<<~SQL)
      MIN(occurred_at) FILTER (WHERE name='catalog_search') AS searched,
      MAX(occurred_at) FILTER (WHERE name='request_submitted') AS requested,
      MAX(occurred_at) AS last_seen,
      (ARRAY_AGG(analytics_visitor_id ORDER BY occurred_at,id) FILTER (WHERE name='catalog_search'))[1] AS visitor
    SQL
    outcomes = AnalyticsEvent.from(visits, :visits).where('searched IS NOT NULL').select(
      :visitor, Arel.sql(AnalyticsEvent.sanitize_sql_array([<<~SQL, finish.utc - Analytics::Collection::IDLE]))
        CASE WHEN requested >= searched THEN 'converted'
             WHEN last_seen <= ? THEN 'left' ELSE 'open' END AS outcome
      SQL
    )
    totals = AnalyticsEvent.from(outcomes, :outcomes).pick(
      *%w[converted left open].map { |key| Arel.sql("COUNT(*) FILTER (WHERE outcome = '#{key}')") },
      Arel.sql("COUNT(DISTINCT visitor) FILTER (WHERE outcome = 'left')")
    )
    {searches: searches, visits: totals, clicks: events.where(name: Analytics::Collection::CLICKS).group(:name).count,
     categories: Category.order(:name).pluck(:name)}
  end

  def workbook(data = rows, save: false)
    bytes, _, status = Open3.capture3("python3", File.join(__dir__, "fill.py"),
      stdin_data: JSON.generate(period: period, rows: data, cumulative: CumulativeActivity.new(self).summary(save: save), **analytics), binmode: true)
    raise "Weekly workbook generation failed" unless status.success? && bytes.start_with?("PK")
    bytes
  end

  def staff
    StaffCredential.joins(:account, :email_contact)
      .where(account_id: AccountRole.where(role: %w[moderator administrator]).select(:account_id))
      .where("accounts.status = 'active' AND account_contacts.kind = 'email' AND account_contacts.revoked_at IS NULL AND account_contacts.account_id = accounts.id")
  end

  def address(credential)
    email = Journeys::Support.decrypt(credential.email_contact.value_ciphertext).strip
    raise "Invalid staff address" unless email.match?(/\A[^\s,;<>@]+@[^\s,;<>@]+\.[^\s,;<>@]+\z/) && Mail::Address.new(email).address == email
    email
  end

  def deliver!
    date = finish.to_date.iso8601
    ids = staff.pluck(:account_id)
    raise "No active weekly report recipients" if ids.empty?
    file = workbook(save: true)
    failures = []
    ids.each do |id|
      credential = staff.find_by(account_id: id)
      next unless credential
      attrs = {entity_type: "Account", entity_id: id, reason_code: "weekly_#{date}"}
      key = SecureRandom.uuid
      begin
        email = address(credential)
        claimed = Account.transaction do
          Account.lock.find(id)
          history = AuditEvent.where(attrs)
          next false if history.exists?(action: "weekly_sent")
          raise "Review prior delivery" if history.exists?(action: "weekly_sending")
          next false unless staff.exists?(account_id: id, email_contact_id: credential.email_contact_id)
          AuditEvent.create!(**attrs, action: "weekly_sending", correlation_id: key)
        end
        next unless claimed
        WeeklyActivityMailer.report(email, date, period, file).deliver_now
        AuditEvent.create!(**attrs, action: "weekly_sent", correlation_id: key)
      rescue StandardError => e
        failures << e.class.name
      end
    end
    raise "Check weekly report deliveries: #{failures.join(', ')}" if failures.any?
  end
end
