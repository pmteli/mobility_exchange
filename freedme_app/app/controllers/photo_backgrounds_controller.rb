class PhotoBackgroundsController < AuthenticatedController
  before_action :require_moderator
  rescue_from Journeys::Error, with: :background_error

  def show
    @photo = ListingPhoto.find(params[:id])
    @edit = PhotoBackgroundEdit.find_by(listing_photo_id: @photo.id)
  end

  def update
    photo = ListingPhoto.find(params[:id])
    EquipmentMedia::BackgroundRemoval.change!(current_account, photo, params[:operation])
    redirect_to photo_background_path(photo), notice: params[:operation] == 'remove' ? 'Background removal queued. Refresh shortly to see the preview.' : 'Photo display updated.'
  end

  private
  def require_moderator
    Journeys::Workflow.new(current_account).staff!
  end

  def background_error(error)
    redirect_to activity_path, alert: error.message
  end
end
