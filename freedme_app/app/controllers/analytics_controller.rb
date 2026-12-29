class AnalyticsController < ApplicationController
  before_action :no_cache
  def preferences
  end

  def consent
    choice = params[:choice] == 'accept' ? 'accept' : 'decline'
    choice = 'decline' if analytics_excluded?
    cookies.signed[:analytics_choice] = {value: choice, expires: 6.months.from_now, httponly: true, secure: request.ssl?, same_site: :lax}
    if choice == 'decline'
      visitors.update_all(consented: false)
      cookies.delete(:analytics_visitor)
    end
    redirect_to analytics_preferences_path, notice: 'Analytics preference saved for this browser.'
  end

  def context
    return render json: {enabled: false} unless analytics_allowed?
    visitor = current_visitor
    render json: {enabled: true}
  rescue StandardError
    render json: {enabled: false}
  end

  # Allow clicks immediately after page views without writing the login session.
  rate_limit to: 120, within: 1.minute, only: :create, by: -> { cookies.signed[:analytics_visitor] || Digest::SHA256.hexdigest(request.remote_ip.to_s) }
  def create
    return head :no_content unless analytics_allowed?
    name, page = params[:name].to_s, params[:page].to_s
    return head :unprocessable_entity unless Analytics::Collection::CLIENT_EVENTS.include?(name) && Analytics::Collection::PAGES.include?(page) && params[:key].to_s.match?(/\A[0-9a-f-]{36}\z/)
    key = params[:key]
    if name == 'catalog_search'
      key, details = Analytics::CatalogSearch.verifier.verified(params[:snapshot].to_s)
      return head :unprocessable_entity unless page == 'equipment' && details
    end
    Analytics::Collection.capture(current_visitor, name, page: page, key: key, user_agent: request.user_agent,
      seconds: params[:seconds], search_details: details)
    head :no_content
  rescue StandardError
    head :no_content
  end

  def dashboard
    return head :forbidden unless current_account && AccountRole.exists?(account_id: current_account.id, role: %w[administrator moderator])
    @events = AnalyticsEvent.where('occurred_at > ?', 30.days.ago)
    @counts = @events.group(:name).count
    @pages = @events.where(name: 'page_view').group(:page).count
    @devices = @events.where(name: 'page_view').group(:device).count
    @visitors = @events.distinct.count(:analytics_visitor_id)
    @searches = @events.where(name: 'catalog_search')
    @search_filters = @searches.group(Arel.sql("search_details->>'category'"), Arel.sql("search_details->>'offer'")).count
    @empty_searches = @searches.where("search_details->>'total' = '0'").count
    @outcomes = Analytics::SearchVisits.summary(@events)
    @search_page = params[:search_page].to_s.to_i.clamp(1, [(@search_filters.values.sum / 25.0).ceil, 1].max)
    @recent_searches = @searches.order(occurred_at: :desc, id: :desc).offset((@search_page - 1) * 25).limit(25)
    @delivery = @events.group(:delivery_status).count
  end

  private
  def no_cache
    response.headers['Cache-Control'] = 'no-store'
  end
  def visitors
    scope = AnalyticsVisitor.where(token: cookies.signed[:analytics_visitor])
    current_account ? scope.or(AnalyticsVisitor.where(account_id: current_account.id)) : scope
  end
  def current_visitor
    visitor = AnalyticsVisitor.find_by(token: cookies.signed[:analytics_visitor])
    # Never share an authenticated visitor ID across users or with a signed-out session.
    if !visitor || visitor.account_id != current_account&.id || !visitor.consented
      # Preserve only the short visit across anonymous sign-in. Rotate the Matomo ID.
      prior = visitor if current_account && visitor&.consented && visitor.account_id.nil? && visitor.visited_at && visitor.visited_at > Analytics::Collection::IDLE.ago
      visitor = AnalyticsVisitor.create!(visit_key: prior&.visit_key, visited_at: prior&.visited_at, token: SecureRandom.hex(8), account_id: current_account&.id, consented: true, last_seen_at: Time.current)
      cookies.signed[:analytics_visitor] = {value: visitor.token, expires: 90.days.from_now, httponly: true, secure: request.ssl?, same_site: :lax}
    end
    visitor
  end
end
