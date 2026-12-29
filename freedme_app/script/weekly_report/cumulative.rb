# FR017, NFR004. Only finalized, aggregate search data survives raw event expiry.
class ReportCheckpoint < ApplicationRecord
  self.table_name = "freedme.report_checkpoints"
  self.primary_key = "cutoff"
end

class CumulativeActivity
  START = Time.utc(1970)
  TRACKING = Time.utc(2026, 12, 28)
  # HyperLogLog. Register maxima allow approximate deduplication across weeks
  # without retaining a list of browsers. Standard error is about 1.6%.
  BITS = 12
  SIZE = 1 << BITS

  def initialize(report)
    @report = report
    @finish = report.finish.utc
  end

  def observe(registers, visitor)
    hash = Digest::SHA256.digest(visitor).unpack1("Q>")
    bucket = hash & (SIZE - 1)
    registers[bucket] = [registers[bucket], 65 - BITS - (hash >> BITS).bit_length].max
  end

  def estimate(registers)
    zeros = registers.count(0)
    estimate = 0.7213 / (1 + 1.079 / SIZE) * SIZE**2 / registers.sum { |n| 2.0**(-n) }
    estimate = SIZE * Math.log(SIZE.to_f / zeros) if zeros.positive? && estimate <= 2.5 * SIZE
    estimate.round
  end

  def activity
    # Re-evaluate all requests so a later pickup updates the original request.
    sql = File.read(File.join(__dir__, "activity.sql")).split("ORDER BY happened, metric").first
    query = Account.sanitize_sql_array([sql, {start_at: START, end_at: @finish}])
    groups = Account.connection.select_rows(<<~SQL)
      SELECT metric, category, offer, picked_up, COUNT(*), MIN(happened)
      FROM (#{query}) activities GROUP BY metric, category, offer, picked_up
    SQL
    counts, donations, requests, offers = Array.new(4) { Hash.new(0) }
    completed = 0
    groups.each do |metric, category, offer, pickup, n, _|
      counts[metric] += n
      if metric == "Equipment donated"
        donations[category] += n
        offers[offer] += n
      elsif metric == "Equipment requested"
        requests[category] += n
        completed += n if pickup == "Yes"
      end
    end
    first = groups.map(&:last).min&.in_time_zone(WeeklyActivityReport::ZONE)
    {metrics: counts, donations: donations, requests: requests, offers: offers, completed: completed,
     period: "From #{first&.strftime('%b %-d, %Y') || 'inception'} to #{@report.finish.strftime('%b %-d, %Y %l %p %Z')} (end excluded)"}
  end

  def extend_totals(totals, from, to, archive: false)
    events = AnalyticsEvent.where(occurred_at: from...to)
    clicks = events.where(name: Analytics::Collection::CLICKS).group(:name).count
    clicks.each { |name, n| totals['clicks'][name] = totals['clicks'].fetch(name, 0) + n }
    events.where(name: 'catalog_search').group(Arel.sql("search_details->>'category'"),
      Arel.sql("search_details->>'keyword'"), Arel.sql("(search_details->>'total')::int = 0")).count.each do |(category, keyword, empty), n|
      totals['searches'][category] = totals['searches'].fetch(category, 0) + n
      totals['keywords'] += n if keyword == 'true'
      totals['empty'] += n if empty
    end
    # Assign a visit to its first search, observing later activity through report cutoff.
    visits = AnalyticsEvent.where.not(visit_key: nil).where('occurred_at < ?', @finish).group(:visit_key)
      .having("MIN(occurred_at) FILTER (WHERE name='catalog_search') >= ? AND MIN(occurred_at) FILTER (WHERE name='catalog_search') < ?", from, to)
    visits.pluck(*[
      "MIN(occurred_at) FILTER (WHERE name='catalog_search')",
      "MAX(occurred_at) FILTER (WHERE name='request_submitted')", "MAX(occurred_at)",
      "(ARRAY_AGG(analytics_visitor_id ORDER BY occurred_at,id) FILTER (WHERE name='catalog_search'))[1]"
    ].map { |field| Arel.sql(field) }).each do |searched, requested, last, visitor|
      if requested && requested >= searched
        totals['visits'][0] += 1
      elsif last <= @finish - Analytics::Collection::IDLE
        totals['visits'][1] += 1
        observe(totals['registers'], visitor)
      else
        totals['visits'][2] += 1
      end
    end
    if archive && totals['visits'][2].zero?
      ReportCheckpoint.insert_all([{cutoff: to, totals: totals}])
    end
  end

  def summary(save: false)
    cutoff = @report.start.utc
    previous = ReportCheckpoint.where('cutoff <= ?', cutoff).order(cutoff: :desc).first
    totals = previous&.totals || {'clicks'=>{}, 'searches'=>{}, 'keywords'=>0, 'empty'=>0,
      'visits'=>[0,0,0], 'registers'=>Array.new(SIZE, 0)}
    from = previous&.cutoff || TRACKING
    if from < cutoff
      extend_totals(totals, from, cutoff, archive: save)
      from = cutoff
    end
    extend_totals(totals, from, @finish) if from < @finish
    totals['visits'] << [estimate(totals.delete('registers')), totals['visits'][1]].min
    totals.merge(activity)
  end
end
