module Analytics
  # FR017. Multiple searches in one visit count once. A click alone is not a request.
  module SearchVisits
    def self.summary(events)
      visits = events.where.not(visit_key: nil).group(:visit_key).select(<<~SQL)
        MIN(occurred_at) FILTER (WHERE name = 'catalog_search') AS searched,
        MAX(occurred_at) FILTER (WHERE name = 'request_submitted') AS requested,
        MAX(occurred_at) AS last_activity,
        (ARRAY_AGG(analytics_visitor_id ORDER BY occurred_at, id) FILTER (WHERE name = 'catalog_search'))[1] AS visitor
      SQL
      outcomes = AnalyticsEvent.from(visits, :visits).where('searched IS NOT NULL').select(
        :visitor, Arel.sql(AnalyticsEvent.sanitize_sql_array([<<~SQL, Collection::IDLE.ago]))
          CASE WHEN requested >= searched THEN 'converted'
               WHEN last_activity <= ? THEN 'left'
               ELSE 'open' END AS outcome
        SQL
      )
      AnalyticsEvent.from(outcomes, :outcomes).pick(
        Arel.sql("COUNT(*) FILTER (WHERE outcome = 'converted')"),
        Arel.sql("COUNT(*) FILTER (WHERE outcome = 'open')"),
        Arel.sql("COUNT(*) FILTER (WHERE outcome = 'left')"),
        Arel.sql("COUNT(DISTINCT visitor) FILTER (WHERE outcome = 'left')")
      )
    end
  end
end
