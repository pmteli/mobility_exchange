module Integrations
  # FR003/FR018: enqueue once, in the same transaction as completed registration.
  class RegistrationAlert
    def self.enqueue!(account, phone:)
      moderators = Account.where(status: "active", id: AccountRole.where(role: "moderator").select(:account_id))
      moderators.find_each do |moderator|
        contact = AccountContact.find_by(account_id: moderator.id, kind: "mobile", revoked_at: nil)
        next unless contact&.verified_at && SmsConsent.allowed?(contact.lookup_hmac, account_id: moderator.id)

        SmsGateway.new.deliver(to: Journeys::Support.decrypt(contact.value_ciphertext),
          template: "moderator_registration", parameters: { display_name: account.display_name, phone: phone },
          idempotency_key: "registration-alert-#{account.id}-#{moderator.id}", account_id: moderator.id)
      end
    end
  end
end
