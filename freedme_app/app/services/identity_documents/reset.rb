module IdentityDocuments
  # PRS FR021/FR022, NFR004; explicit moderator reset decision, November 2026.
  class Reset
    def self.call!(actor:, account:)
      raise Journeys::Error, 'Moderator access is required.' unless actor&.status == 'active' && AccountRole.exists?(account_id: actor.id, role: 'moderator')
      raise Journeys::Error, 'Choose an active member account.' unless account.status == 'active' && !Staff::Authentication.staff?(account)
      account.with_lock do
        evidence = IdentityEvidence.where(submitted_by: account.id).lock.to_a
        uploads = IdentityDocumentUpload.where(account_id: account.id).lock.to_a
        raise Journeys::Error, 'A document scan is still processing. Retry after it finishes.' if uploads.any? { |record| record.state == 'processing' }
        now = Time.current
        ids = evidence.map(&:id)
        DisclosureGrant.where(evidence_id: ids, revoked_at: nil).update_all(revoked_at: now)
        evidence.each { |record| record.update!(review_state: 'revoked') }
        BorrowerField.where(evidence_id: ids).delete_all
        uploads.each do |record|
          record.update!(fields_ciphertext: nil, image_ciphertext: nil,
            image_deleted_at: record.image_deleted_at || now, state: 'failed', confirmed_at: nil, purge_due_at: now)
        end
        AuditEvent.create!(actor_id: actor.id, action: 'identity_verification_reset', entity_type: 'Account',
          entity_id: account.id, reason_code: 'moderator_identity_reset', correlation_id: SecureRandom.uuid)
      end
    end
  end
end
