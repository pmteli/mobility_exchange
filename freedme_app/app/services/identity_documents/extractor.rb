module IdentityDocuments
  class Extractor
    FIELDS = %w[first_name last_name home_address zip_code].freeze
    def initialize(client: nil)
      @client = client || Aws::Textract::Client.new(region: ENV.fetch('AWS_REGION', 'us-west-2'), retry_limit: 0, http_open_timeout: 3, http_read_timeout: 25)
    end
    def extract(bytes, kind)
      raise Journeys::Error, 'Upload a government-issued ID showing your name and address.' unless kind == 'government_id'
      response = @client.analyze_id(document_pages: [{bytes: bytes}])
      raw = Array(response.identity_documents).flat_map { |document| Array(document.identity_document_fields) }.to_h { |f| [f.type&.text, f.value_detection&.text.to_s.strip] }
      fields = {'first_name' => raw['FIRST_NAME'], 'last_name' => raw['LAST_NAME'],
        'home_address' => [raw['ADDRESS'],raw['CITY_IN_ADDRESS'],raw['STATE_IN_ADDRESS']].compact.reject(&:blank?).join(', '), 'zip_code' => raw['ZIP_CODE_IN_ADDRESS']}
      # Keep only the four requested fields. Never persist raw provider responses,
      # document numbers, dates of birth, photos of faces, or financial fields.
      fields = FIELDS.to_h { |key| [key, fields[key].to_s.strip] }
      fields['zip_code'] = fields['zip_code'].sub(/\A(\d{5})(\d{4})\z/, '\\1-\\2')
      unless fields.values.all?(&:present?) && fields.values.all? { |v| v.length <= 500 } && fields['zip_code'].match?(/\A\d{5}(?:-\d{4})?\z/)
        raise Journeys::Error, 'We could not extract your full name, residential address and ZIP code. Please upload a clear current-address government ID. A passport without an address is not sufficient.'
      end
      fields
    end
  end
end
