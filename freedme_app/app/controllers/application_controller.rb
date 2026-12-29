class ApplicationController < ActionController::Base
  helper_method :current_account
  before_action :honor_analytics_privacy_signal
  private def analytics_excluded?
    request.headers['DNT'] == '1' || request.headers['Sec-GPC'] == '1' || request.user_agent.to_s.match?(/bot|crawler|spider|headless/i) || (current_account && Staff::Authentication.staff?(current_account))
  end
  private def analytics_allowed?
    Analytics::Configuration.enabled? && cookies.signed[:analytics_choice] != 'decline' && !analytics_excluded?
  end

  private def with_request_analytics(&block)
    token = cookies.signed[:analytics_visitor] if analytics_allowed?
    Analytics::Browser.set(token: token, &block)
  end

  private def honor_analytics_privacy_signal
    return unless Analytics::Configuration.enabled? && (request.headers['DNT'] == '1' || request.headers['Sec-GPC'] == '1')
    AnalyticsVisitor.where(token: cookies.signed[:analytics_visitor]).update_all(consented: false)
    AnalyticsVisitor.where(account_id: current_account.id).update_all(consented: false) if current_account
  rescue StandardError => error
    Rails.logger.warn("Analytics privacy signal unavailable: #{error.class.name}")
  end
  def current_account
    return nil unless Journeys::Support.enabled? && session[:expires_at].to_i > Time.current.to_i
    account = @current_account ||= Account.find_by(id: session[:account_id], status: "active")
    if Staff::Authentication.staff?(account)
      credential = StaffCredential.find_by(account_id: account.id)
      return nil unless credential&.mfa_enrolled_at && credential.session_version.present? && session[:staff_auth_version] == credential.session_version
    end
    account
  end
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern
end
