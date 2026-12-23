require "timeout"
module EquipmentMedia
  class Photos
    MAX_BYTES = 5.megabytes
    # FR005, FR035. Log only predefined categories, never user data or paths.
    PROCESSOR_ERRORS = {
      10 => [:resolution, "This photo is over 25 megapixels after upload. Try standard camera mode or choose a smaller copy."],
      11 => [:animated, "Choose a still photo instead of an animated image."],
      12 => [:memory, "We couldn’t resize this photo. Try a smaller copy or take a new photo in standard mode."],
      13 => [:decode, "We couldn’t open this photo. Try taking it again or save a new JPG, JPEG, or PNG copy."],
      14 => [:write, "We couldn’t save your photo. Please try again in a few minutes."]
    }.freeze
    def self.fail_photo!(reason, message)
      Rails.logger.warn("Equipment photo processing failed reason=#{reason}")
      raise Journeys::Error, message
    end
    def self.root
      Rails.root.join("storage", Rails.env.test? ? "test_equipment_photos" : "equipment_photos")
    end
    def self.path(key)
      raise ActiveRecord::RecordNotFound unless key.to_s.match?(/\A[0-9a-f-]{36}\.jpg\z/)
      root.join(key)
    end
    def self.prepare(upload)
      unless upload.respond_to?(:tempfile) && upload.size.between?(1, MAX_BYTES)
        fail_photo!(:size, "Choose a JPG, JPEG, or PNG up to 5 MB if automatic resizing is unavailable.")
      end
      header = File.binread(upload.tempfile.path, 8)
      unless header.start_with?("\xff\xd8\xff".b) || header == "\x89PNG\r\n\x1a\n".b
        fail_photo!(:format, "Choose a JPG, JPEG, or PNG photo. For HEIC, export a JPEG copy first.")
      end
      FileUtils.mkdir_p(root)
      key = "#{SecureRandom.uuid}.jpg"
      output = path(key)
      pid = Process.spawn("python3", Rails.root.join("script/sanitize_equipment_photo.py").to_s, upload.tempfile.path, output.to_s, out: File::NULL, err: File::NULL)
      begin
        _, status = Timeout.timeout(20) { Process.wait2(pid) }
      rescue Timeout::Error
        Process.kill("KILL", pid) rescue nil
        Process.wait(pid) rescue nil
        fail_photo!(:timeout, "This photo took too long to process. Try a smaller image.")
      end
      unless status.success?
        reason, message = PROCESSOR_ERRORS.fetch(status.exitstatus) do
          [status.signaled? ? :interrupted : :processor, "We couldn’t process this photo right now. Please try again in a few minutes."]
        end
        fail_photo!(reason, message)
      end
      fail_photo!(:missing_output, "We couldn’t save your photo. Please try again.") unless output.file? && output.size.positive?
      fail_photo!(:output_size, "This photo is still too large. Please choose a smaller copy.") if output.size > MAX_BYTES
      {sanitized_object_key: key, mime_type: "image/jpeg", byte_size: output.size, metadata_stripped_at: Time.current, state: "processing"}
    rescue SystemCallError
      FileUtils.rm_f(output) if output
      fail_photo!(:system, "Photo storage is temporarily unavailable. Please try again in a few minutes.")
    rescue StandardError
      FileUtils.rm_f(output) if output
      raise
    end
    def self.copy(photo)
      photo.attributes.slice("sanitized_object_key", "mime_type", "byte_size", "metadata_stripped_at").symbolize_keys.merge(state: "processing", background_source_photo_id: photo.id)
    end
  end
end
