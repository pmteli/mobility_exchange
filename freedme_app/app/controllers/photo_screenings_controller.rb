class PhotoScreeningsController < AuthenticatedController
  def create
    Journeys::Workflow.new(current_account).member!
    photo = EquipmentMedia::Photos.prepare(params[:photo])
    result = EquipmentMedia::Moderation.check(EquipmentMedia::Photos.path(photo[:sanitized_object_key]), current_account)
    state = result[:state].to_s == 'accepted' && result[:equipment_category].to_s != 'recognized' ? 'supplementary' : result[:state].to_s
    event = {'accepted' => 'photo_accepted', 'supplementary' => 'photo_unrecognized', 'rejected' => 'photo_rejected'}[state]
    Analytics::Collection.for_account(current_account.id, event, key: "screen:#{request.request_id}") if event
    response.headers["Cache-Control"] = "no-store"
    render json: result, status: result[:state] == "unavailable" ? :service_unavailable : :ok
  rescue Journeys::Error => error
    Analytics::Collection.for_account(current_account&.id, 'photo_upload_failed', key: "photo-failed:#{request.request_id}")
    render json: {state: "unavailable", message: error.message}, status: :unprocessable_entity
  ensure
    FileUtils.rm_f(EquipmentMedia::Photos.path(photo[:sanitized_object_key])) if photo
  end
end
