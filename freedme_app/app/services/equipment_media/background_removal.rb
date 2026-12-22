require 'timeout'
require 'tempfile'
module EquipmentMedia
  class BackgroundRemoval
    def self.enabled?
      ENV['BACKGROUND_REMOVAL_ENABLED'] == 'true'
    end

    def self.change!(actor, photo, action)
      Journeys::Workflow.new(actor).staff!
      listing = Listing.find(photo.revision.listing_id)
      listing.with_lock do
        Journeys::Support.active!(listing.donor, listing)
        unless [listing.current_revision_id, listing.approved_revision_id].include?(photo.revision_id)
          raise Journeys::Error, 'This photo belongs to an older revision. Reload the equipment.'
        end
        edit = PhotoBackgroundEdit.find_by(listing_photo_id: photo.id)
        case action
        when 'remove'
          raise Journeys::Error, 'Background removal is not enabled yet.' unless enabled?
          raise Journeys::Error, 'Photo unavailable.' unless Photos.path(photo.sanitized_object_key).file?
          return edit if edit && %w[queued processing ready].include?(edit.state)
          edit ||= PhotoBackgroundEdit.new(listing_photo_id: photo.id)
          edit.update!(state: 'queued', applied: false, png_data: nil, started_at: nil)
        when 'apply', 'restore'
          raise Journeys::Error, 'Generate a preview first.' unless edit&.state == 'ready'
          edit.update!(applied: action == 'apply')
        else
          raise Journeys::Error, 'Unknown photo action.'
        end
        Journeys::Support.audit(actor, "photo_background_#{action}", photo)
        edit
      end
    end

    # Dedicated worker: never load the model in Rails web or the SMS worker.
    def self.run_one!
      return unless enabled?
      PhotoBackgroundEdit.where(state: 'processing').where('started_at < ?', 5.minutes.ago).update_all(state: 'failed', updated_at: Time.current)
      edit = nil
      PhotoBackgroundEdit.transaction do
        edit = PhotoBackgroundEdit.where(state: 'queued').order(:created_at).lock('FOR UPDATE SKIP LOCKED').first
        edit&.update!(state: 'processing', started_at: Time.current)
      end
      return unless edit
      photo = edit.listing_photo
      bytes = process(Photos.path(photo.sanitized_object_key))
      edit.with_lock { edit.update!(state: 'ready', png_data: bytes) if edit.state == 'processing' }
    rescue ActiveRecord::RecordNotFound
      # Photo/account deleted during processing: discard output, never recreate it.
    rescue StandardError => error
      PhotoBackgroundEdit.where(id: edit&.id, state: 'processing').update_all(state: 'failed', updated_at: Time.current)
      Rails.logger.warn("Background removal failed: #{error.class.name}")
    end

    def self.process(input)
      Tempfile.create(['freedme-cutout', '.png']) do |output|
        pid = Process.spawn(ENV.fetch('BACKGROUND_REMOVAL_PYTHON'), Rails.root.join('script/remove_equipment_background.py').to_s,
          input.to_s, output.path, out: File::NULL, err: File::NULL)
        begin
          _, status = Timeout.timeout(90) { Process.wait2(pid) }
        rescue Timeout::Error
          Process.kill('KILL', pid) rescue nil
          Process.wait(pid) rescue nil
          raise Journeys::Error, 'Background removal timed out.'
        end
        raise Journeys::Error, 'Unable to remove the background.' unless status.success? && output.size.between?(1, Photos::MAX_BYTES)
        bytes = File.binread(output.path)
        raise Journeys::Error, 'Invalid result.' unless bytes.start_with?("\x89PNG\r\n\x1a\n".b)
        bytes
      end
    end
  end
end
