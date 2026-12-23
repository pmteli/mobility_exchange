module Journeys
  module Support
    def self.enabled?
      production? || test_tools?
    end
    def self.production?
      Rails.configuration.x.production_workflows == true
    end
    def self.test_tools?
      !production? && (Rails.env.development? || Rails.env.test? || Rails.configuration.x.hosted_demo == true)
    end
    def self.require_test_tools!
      raise Error, "Test tools are disabled." unless test_tools?
    end
    def self.simulated_sms?
      test_tools? && !Integrations::TwilioClient.live?
    end
    def self.verification_guard!
      guard!
      raise Error, "Mobile verification is temporarily unavailable." if production? && !Integrations::TwilioClient.live?
    end
    def self.key_version
      production? ? "production-v1" : "fictional-seed-v1"
    end
    def self.guard!
      raise Error, "Account workflows are disabled." unless enabled?
    end
    def self.key
      Rails.application.key_generator.generate_key(production? ? "freedme production contacts v1" : "freedme fictional seed contacts v1", 32)
    end
    def self.encrypt(value)
      ActiveSupport::MessageEncryptor.new(key).encrypt_and_sign(value.to_s)
    end
    def self.decrypt(value)
      ActiveSupport::MessageEncryptor.new(key).decrypt_and_verify(value)
    end
    def self.digest(value)
      OpenSSL::HMAC.digest("SHA256", key, value.to_s)
    end
    def self.phone(value)
      digits = value.to_s.gsub(/\D/, "")
      digits = "1#{digits}" if digits.length == 10
      raise Error, "Enter a US mobile number with 10 digits." unless digits.match?(/\A1[2-9]\d{9}\z/)
      "+#{digits}"
    end
    def self.notify(account, template, parameters = {}, key: SecureRandom.uuid)
      guard!
      return if account.status == "closed"
      contact = AccountContact.find_by!(account_id: account.id, kind: "mobile", revoked_at: nil)
      Integrations::SmsGateway.new.deliver(to: decrypt(contact.value_ciphertext), template: template,
        parameters: parameters, idempotency_key: key, account_id: account.id)
    end
    def self.audit(actor, action, record)
      AuditEvent.create!(actor_id: actor.id, action: action, entity_type: record.class.name,
        entity_id: record.id, reason_code: (production? ? "workflow" : "local_simulation"), correlation_id: SecureRandom.uuid)
    end
    def self.active!(actor, listing = nil)
      raise Error, "This account is not active." unless actor.status == "active"
      holds = Restriction.where(released_at: nil)
      raise Error, "An account restriction prevents this action." if holds.where(account_id: actor.id).exists?
      raise Error, "An equipment restriction prevents this action." if listing && holds.where(listing_id: listing.id).exists?
    end
  end
end
