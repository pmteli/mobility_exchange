class EquipmentController < ApplicationController
  before_action :validate_catalog_inputs, only: :index

  def index
    @categories = Category.order(:name)
    @equipment = EquipmentCatalog.call(**params.permit(:query, :category_id, :offer_kind, :page).to_h.symbolize_keys)
    @page = params[:page].to_i.clamp(1, 1000)
    if !params.key?(:page) && params.slice(:query, :category_id, :offer_kind).present? && analytics_allowed?
      @search_snapshot = Analytics::CatalogSearch.snapshot(@equipment, @categories, params)
    end
  end
  def category
    @guide = EquipmentGuide::ALL[params[:slug]]
    return head :not_found unless @guide

    @category = Category.find_by!(code: @guide.code)
    @equipment = EquipmentCatalog.call(category_id: @category.id).limit(3).to_a
  end

  def show
    @listing = Listing.find(params[:id])
    @moderator_view = current_account && AccountRole.exists?(account_id: current_account.id, role: "moderator")
    authorized = current_account && (@listing.donor_id == current_account.id || @moderator_view || Exchange.where(listing_id: @listing.id, requester_id: current_account.id).exists? || EquipmentQuestion.where(listing_id: @listing.id, requester_id: current_account.id).exists?)
    raise ActiveRecord::RecordNotFound unless AvailableListingCard.exists?(id: @listing.id) || authorized
    @item = ListingRevision.find(@listing.current_revision_id)
    @donor_name = @listing.donor.display_name
    @held = Exchange.where(listing_id: @listing.id, state: Journeys::Workflow::ACTIVE).exists?
  end

  private

  def validate_catalog_inputs
    # Strong parameters can discard structured filters while views still read
    # the original params. Validate before either querying or rendering them.
    valid = params.slice(:query, :category_id, :offer_kind, :page).values.all? do |value|
      value.nil? || (value.is_a?(String) && value.valid_encoding? && !value.include?("\0"))
    end
    render plain: "Invalid search parameters.", status: :bad_request unless valid
  end
end
