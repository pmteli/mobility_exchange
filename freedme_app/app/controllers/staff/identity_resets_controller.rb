class Staff::IdentityResetsController < AuthenticatedController
  before_action :require_moderator
  def new; end

  def lookup
    phone = Journeys::Support.phone(params[:mobile])
    ids = AccountContact.where(kind: 'mobile', lookup_hmac: Journeys::Support.digest(phone), revoked_at: nil).pluck(:account_id)
    @accounts = Account.where(id: ids, status: 'active').reject { |account| Staff::Authentication.staff?(account) }
    flash.now[:alert] = 'No active member account was found for that mobile number.' if @accounts.empty?
    render :new
  rescue Journeys::Error => error
    flash.now[:alert] = error.message
    render :new, status: :unprocessable_entity
  end

  def create
    raise Journeys::Error, 'Confirm the identity reset before continuing.' unless params[:confirmed] == '1'
    account = Account.find(params[:account_id])
    IdentityDocuments::Reset.call!(actor: current_account, account: account)
    redirect_to activity_path(anchor: 'panel-documents'), notice: 'Identity verification reset. Stored identity details and document images were removed from live records. The member must verify again for a new request.'
  rescue Journeys::Error => error
    redirect_to new_staff_identity_reset_path, alert: error.message
  end

  private
  def require_moderator
    head :forbidden unless AccountRole.exists?(account_id: current_account.id, role: 'moderator')
  end
end
