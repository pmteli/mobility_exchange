class AnalyticsEvent < ApplicationRecord
  self.table_name = 'freedme.analytics_events'
  belongs_to :analytics_visitor
end
