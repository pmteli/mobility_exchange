class AnalyticsController < ApplicationController
  before_action :no_cache
  def preferences
  end

  def consent
    choice = params[:choice] == 'accept' ? 'accept' : 'decline'
    choice = 'decline' if excluded?
    cookies.signed[:analytics_choice] = {value: choice, expires: 6.months.from_now, httponly: true, secure: request.ssl?, same_site: :lax}
    if choice == 'decline'
      visitors.update_all(consented: false)
      cookies.delete(:analytics_visitor)
    end
    redirect_to analytics_preferences_path, notice: 'Analytics preference saved for this browser.'
  end

  def context
    return render json: {enabled: false} unless allowed?
    visitor = current_visitor
    render json: {enabled: true}
  rescue StandardError
    render json: {enabled: false}
  end

  def create
    return head :no_content unless allowed?
    name, page = params[:name].to_s, params[:page].to_s
    return head :unprocessable_entity unless Analytics::Collection::CLIENT_EVENTS.include?(name) && Analytics::Collection::PAGES.include?(page) && params[:key].to_s.match?(/\A[0-9a-f-]{36}\z/)
    # Bound accidental heartbeat loops, including retries. No submitted content is accepted.
    return head :too_many_requests if session[:analytics_last_event].to_f > Time.current.to_f - 0.25
    session[:analytics_last_event] = Time.current.to_f
    Analytics::Collection.capture(current_visitor, name, page: page, key: params[:key], user_agent: request.user_agent, seconds: params[:seconds])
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
    @delivery = @events.group(:delivery_status).count
  end

  private
  def no_cache
    response.headers['Cache-Control'] = 'no-store'
  end
  def excluded?
    request.headers['DNT'] == '1' || request.headers['Sec-GPC'] == '1' || request.user_agent.to_s.match?(/bot|crawler|spider|headless/i) || (current_account && Staff::Authentication.staff?(current_account))
  end
  def allowed?
    Analytics::Configuration.enabled? && cookies.signed[:analytics_choice] != 'decline' && !excluded?
  end
  def visitors
    scope = AnalyticsVisitor.where(token: cookies.signed[:analytics_visitor])
    current_account ? scope.or(AnalyticsVisitor.where(account_id: current_account.id)) : scope
  end
  def current_visitor
    visitor = AnalyticsVisitor.find_by(token: cookies.signed[:analytics_visitor])
    # Never share an authenticated visitor ID across users or with a signed-out session.
    if !visitor || visitor.account_id != current_account&.id || !visitor.consented
      visitor = AnalyticsVisitor.create!(token: SecureRandom.hex(8), account_id: current_account&.id, consented: true, last_seen_at: Time.current)
      cookies.signed[:analytics_visitor] = {value: visitor.token, expires: 90.days.from_now, httponly: true, secure: request.ssl?, same_site: :lax}
    end
    visitor
  end
end
