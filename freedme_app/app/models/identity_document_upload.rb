class IdentityDocumentUpload < ApplicationRecord
  self.table_name = 'freedme.identity_document_uploads'
  belongs_to :account
  belongs_to :listing
  after_update_commit do
    if saved_change_to_state? && state == 'confirmed'
      Analytics::Collection.for_account(account_id, 'identity_confirmed', key: "identity:#{id}")
    end
  rescue StandardError => error
    Rails.logger.warn("Analytics identity outcome skipped: #{error.class.name}")
  end
  def name_corrected?
    fields = extracted_fields
    original = fields['_extracted_name']
    original.present? && %w[first_name last_name].any? { |key| original[key].to_s != fields[key].to_s }
  end
  def extracted_fields
    fields_ciphertext ? JSON.parse(IdentityDocuments::Vault.decrypt(fields_ciphertext)) : {}
  end
end
