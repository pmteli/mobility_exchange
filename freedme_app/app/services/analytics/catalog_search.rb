module Analytics
  # FR007–008, NFR004. Only catalog labels and counts, never the search text.
  module CatalogSearch
    def self.snapshot(scope, categories, params)
      names = categories.index_by(&:id).transform_values(&:name)
      counts = scope.except(:limit, :offset, :order).group(:category_id, :offer_kind).count
      results = counts.map { |(id, kind), count| [names.fetch(id, 'Other'), kind, count] }.sort
      details = {
        'category' => names.fetch(params[:category_id].to_s.downcase, 'All equipment'),
        'offer' => %w[gift loan].include?(params[:offer_kind]) ? params[:offer_kind] : 'both',
        'keyword' => params[:query].present?, 'total' => counts.values.sum, 'results' => results
      }
      verifier.generate([SecureRandom.uuid, details], expires_in: 10.minutes)
    rescue StandardError => error
      Rails.logger.warn("Search analytics skipped: #{error.class.name}")
      nil
    end

    def self.verifier
      Rails.application.message_verifier(:catalog_search)
    end
  end
end
