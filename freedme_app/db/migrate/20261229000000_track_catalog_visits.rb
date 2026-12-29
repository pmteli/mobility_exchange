# FR007–008, FR017, NFR004. Random visit keys expire after 30 idle minutes.
class TrackCatalogVisits < ActiveRecord::Migration[8.1]
  def change
    add_column 'freedme.analytics_events', :search_details, :jsonb
    add_column 'freedme.analytics_events', :visit_key, :uuid
    add_column 'freedme.analytics_visitors', :visit_key, :uuid
    add_column 'freedme.analytics_visitors', :visited_at, :datetime
  end
end
