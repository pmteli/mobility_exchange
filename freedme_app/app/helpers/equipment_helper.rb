module EquipmentHelper
  # FR007–008: display public town/ZIP consistently without inferring a private address.
  def equipment_location_label(locality, service_area: nil)
    locality = locality.to_s.strip
    locations = bay_area_location_options
    zip = locality[/\b\d{5}\b/]
    if zip
      matches = locations.select { |row| row["zip_code"] == zip }
      match = matches.find { |row| locality.downcase.include?(row["town"].downcase) } || matches.first
      return "#{match['town']}, #{zip}" if match
      return "Town not provided, #{zip}" if locality == zip
      return locality
    end

    matches = locations.select { |row| row["town"].casecmp?(locality) && row["zip_code"].present? }
    match = matches.find { |row| row["zip_code"] == service_area&.zip_code }
    match ||= matches.first if matches.one?
    return "#{match['town']}, #{match['zip_code']}" if match

    "#{locality.presence || 'Town not provided'}, ZIP not provided"
  end

  def offer_label(item)
    item.offer_kind == "loan" ? "FREE LOAN: UNTIL #{item.loan_until.strftime('%b %-d, %Y')}" : "FREE TO KEEP"
  end
end
