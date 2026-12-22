require "digest"
module EquipmentMedia
  class Moderation
    MESSAGES = {
      "accepted" => "Passed automated screening. Listing still requires moderator approval.",
      "needs_review" => "Needs moderator review. You can continue with your listing.",
      "rejected" => "Please remove this photo. Adult or prohibited content was detected.",
      "unavailable" => "Image screening is unavailable. Please retry; unchecked photos cannot be published."
    }.freeze
    def self.enabled?
      ENV["REKOGNITION_ENABLED"] == "true"
    end
    def self.policy
      mode = ENV.fetch("REKOGNITION_POLICY", "review_only")
      raise Journeys::Error, "Invalid image screening configuration." unless %w[review_only reject_explicit].include?(mode)
      {mode: mode, review: 60.0, reject: 90.0, equipment: ENV["REKOGNITION_EQUIPMENT_ENABLED"] == "true", people: 55.0, food: 80.0, version: "v9-reject-food"}
    end
    def self.policy_key
      Digest::SHA256.hexdigest(policy.to_json)
    end
    def self.client
      Aws::Rekognition::Client.new(region: ENV.fetch("AWS_REGION", "us-west-2"), retry_limit: 0, http_open_timeout: 3, http_read_timeout: 10)
    end
    def self.decision(labels)
      # FR004/FR035: equipment recognition is optional, safety screening is not.
      # All content moderation flags at the screening threshold block submission,
      # regardless of the legacy REKOGNITION_POLICY setting.
      labels.any? { |label| label[:confidence].to_f >= policy[:review] } ? "rejected" : "accepted"
    end
    # FR004/FR035, NFR004: equipment photos must not include people.
    def self.people_present?(labels)
      labels.any? do |label|
        names = [label[:name], *Array(label[:aliases]), *Array(label[:parents])]
        label[:confidence].to_f >= policy[:people] && names.any? { |name| %w[person people human].include?(name.to_s.downcase) }
      end
    end
    # Food names, aliases and parent categories catch specific items such as apples
    # without treating kitchen furniture, utensils or plants as food.
    FOOD_LABELS = %w[food foods fruit fruits vegetable vegetables meal meals snack snacks bread pastry dessert confectionery].freeze
    def self.food_present?(labels)
      labels.any? do |label|
        names = [label[:name], *Array(label[:aliases]), *Array(label[:parents])]
        label[:confidence].to_f >= policy[:food] && names.any? { |name| FOOD_LABELS.include?(name.to_s.downcase) }
      end
    end
    def self.check(path, account)
      return {state: "unavailable", message: MESSAGES["unavailable"]} unless enabled?
      digest = Digest::SHA256.file(path).hexdigest
      result = nil
      PhotoScreening.transaction(requires_new: true) do
        # Account lock serializes duplicate checks and limits paid requests across workers.
        Account.lock.find(account.id)
        record = PhotoScreening.find_or_initialize_by(account_id: account.id, image_digest: digest, policy_key: policy_key)
        if record.checked_at && record.state != "unavailable"
          result = record
        else
          raise Journeys::Error, "Please wait a minute before retrying photo screening." if record.last_attempt_at && record.last_attempt_at > 1.minute.ago
          attempts = PhotoScreening.where(account_id: account.id).where("last_attempt_at > ?", 1.hour.ago).sum(:attempts)
          raise Journeys::Error, "Photo screening limit reached. Try again in an hour." if attempts >= 30
          record.attempts += 1
          record.last_attempt_at = Time.current
          begin
            response = client.detect_moderation_labels(image: {bytes: File.binread(path)}, min_confidence: policy[:review])
            labels = response.moderation_labels.map { |l| {name: l.name, parent_name: l.parent_name, confidence: l.confidence, taxonomy_level: l.taxonomy_level} }
            state = decision(labels)
            model = response.moderation_model_version
            if state != "rejected"
              objects = client.detect_labels(image: {bytes: File.binread(path)}, min_confidence: policy[:people], max_labels: 100, features: ["GENERAL_LABELS"])
              general = objects.labels.map { |l| {source: "equipment", name: l.name, confidence: l.confidence, aliases: Array(l.aliases).map(&:name), parents: Array(l.parents).map(&:name), instances: Array(l.instances).map { |i| {confidence: i.confidence, area: i.bounding_box ? i.bounding_box.width.to_f * i.bounding_box.height.to_f : 0} }} }
              state = "rejected" if people_present?(general) || food_present?(general)
              labels += general
              model = "moderation:#{model};labels:#{objects.label_model_version}"
            end
            record.assign_attributes(state: state, labels: labels, checked_at: Time.current, model_version: model)
          rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, Aws::Errors::MissingCredentialsError => error
            Rails.logger.warn("Image moderation unavailable: #{error.class.name}")
            record.state = "unavailable"
          end
          record.save!
          result = record
        end
      end
      equipment_category = result.state == "accepted" ? "recognized" : nil
      message = MESSAGES.fetch(result.state)
      general = result.labels.map(&:deep_symbolize_keys).select { |label| label[:source] == "equipment" }
      message = "Please upload equipment photos without fruits, vegetables or other food items." if result.state == "rejected" && food_present?(general)
      message = "Please upload photo without people." if result.state == "rejected" && people_present?(general)
      {state: result.state, message: message, equipment_category: equipment_category}
    end
    def self.enforce_set!(photos, account)
      photos.map { |photo| enforce!(photo, account) }
    end
    def self.enforce!(photo, account)
      result = check(Photos.path(photo[:sanitized_object_key]), account)
      raise Journeys::Error, result[:message] unless %w[accepted needs_review].include?(result[:state])
      result
    end
  end
end
