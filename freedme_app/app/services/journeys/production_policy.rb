module Journeys
  # FR006/007/033/036. Only read approved settings. Never create or approve them.
  module ProductionPolicy
    def self.approved?(policy)
      policy&.approved_by && policy.approved_at&.past? && policy.effective_at&.past? &&
          !policy.kind.in?(%w[local_simulation fictional_test_fixture]) &&
          !policy.configuration["simulation_only"] && !policy.configuration["test_only"]
    end

    def self.approved!(policy)
      raise Error, "This service is awaiting policy approval." unless approved?(policy)
      policy
    end

    def self.equipment!
      approved!(PolicyVersion.find_by(id: ENV["FREEDME_EQUIPMENT_POLICY_ID"]))
    end

    # FR004/006/039. The form and the final transaction use the same eligibility rules.
    def self.listing_configurations(policy)
      choices = EquipmentConfiguration.where(policy_id: policy.id, allowed: true).preload(:guidance_policy)
      choices.group_by(&:category_id).filter_map do |id, group|
        [id, group.first] if group.one? && approved?(group.first.guidance_policy)
      end.to_h
    end

    def self.configuration!(policy, category_id)
      available = listing_configurations(policy)
      available.fetch(category_id) do
        message = "We can’t accept this category right now. Please choose a listed category that matches your equipment."
        if Category.where(id: available.keys, code: "walkers").exists?
          message += " For an adult rollator, choose Walkers."
        end
        raise Error, message
      end
    end

    def self.area!(policy, locality)
      areas = ServiceArea.where(policy_id: policy.id, donor_eligible: true)
      zip = locality.to_s[/\b\d{5}\b/]
      area = zip ? areas.find_by(zip_code: zip) : areas.where("lower(city) = ?", locality.to_s.strip.downcase).sole
      area || raise(Error, "Enter an eligible donation ZIP code.")
    rescue ActiveRecord::RecordNotFound, ActiveRecord::SoleRecordExceeded
      raise Error, "Enter an eligible donation ZIP code."
    end

    def self.check_loan!(kind)
      return unless kind == "loan"
      controls = PilotControl.first
      raise Error, "Loans are currently disabled." unless controls&.loans_enabled?
      approved!(controls.loan_policy)
    end

    def self.privacy!
      controls = PilotControl.first
      unless controls&.evidence_collection_enabled? && IdentityDocuments::Intake.enabled?
        raise Error, "Identity verification is temporarily unavailable."
      end
      approved!(controls.privacy_policy)
    end

    # FR038 pilot exception covers the two evidence fields only.
    def self.recall_details_optional?
      ENV["FREEDME_PILOT_OPTIONAL_RECALL_DETAILS"] == "true"
    end

    def self.recall!(source, product, confirmed)
      raise Error, "Confirm the disclosure and recall check before approval." unless confirmed == "1"

      url = source.to_s.strip
      identification = product.to_s.strip
      if !recall_details_optional? && (url.empty? || identification.empty?)
        raise Error, "Enter the recall search source and product identification before approval."
      end
      if url.present?
        uri = URI.parse(url)
        raise Error, "Enter a valid HTTPS recall source." unless uri.is_a?(URI::HTTPS) && uri.host.present? && !uri.userinfo
      end
      { source_url: url, product_identification: identification }
    rescue URI::InvalidURIError
      raise Error, "Enter a valid HTTPS recall source."
    end
  end
end
