# FR006, FR007, FR033, FR036, FR039. Run via bin/rails runner - on the new host.
# Install v2 on a fresh database or upgrade an unchanged v1. The default dry run rolls back.
abort "Production only" unless Rails.env.production? && Journeys::Support.production? && !Journeys::Support.test_tools?
abort "Unexpected database" unless ApplicationRecord.connection.select_value("SELECT current_database()") == "freedme_production"
actor = StaffCredential.find_by!(username: ENV.fetch("APPROVER")).account
Journeys::Support.active!(actor)
abort "Administrator required" unless AccountRole.exists?(account_id: actor.id, role: "administrator")
directory = Rails.root.join("config/data/bay_area_locations.json")
digest = Digest::SHA256.file(directory).hexdigest
abort "Directory changed" unless digest == "f50c066abce3570265926a8430578a779006b2811009b387ee22da2bb983572f"
rows = JSON.parse(directory.read).fetch("locations").select { |r| r["zip_code"] }.sort_by { |r| r.fetch("zip_code") }
abort "Unexpected coverage" unless rows.size == 436 && rows.pluck("zip_code").uniq.size == rows.size

def install_policy(actor, kind, content, version: "1")
  content = JSON.generate(content)
  sha = Digest::SHA256.hexdigest(content)
  policy = PolicyVersion.create!(kind: kind, version: version, content_sha256: sha,
    content_object_key: "db://freedme/policy_versions/#{kind}/#{version}/configuration/content",
    configuration: {content: content}, approved_by: actor.id, approved_at: Time.current, effective_at: Time.current)
  Journeys::Support.audit(actor, "policy_approved", policy)
  policy
end

def configure_equipment(actor, rows, rules, digest)
  manifest = {directory_sha256: digest, eligible_for: %w[donor recipient], areas: rows, rules: rules}
  approval = Digest::SHA256.hexdigest(JSON.generate(manifest))
  commit = ENV["APPROVED_MANIFEST"] == approval
  puts "Manifest #{approval}"
  ApplicationRecord.transaction do
    ApplicationRecord.connection.execute("LOCK TABLE freedme.policy_versions IN SHARE ROW EXCLUSIVE MODE")
    previous = {}
    if PolicyVersion.exists?(kind: "equipment")
      original = Journeys::ProductionPolicy.equipment!
      expected = manifest.merge(rules: rules.except("other"))
      abort "Expected the original six categories and service areas" unless original.kind == "equipment" &&
        original.version == "1" && original.configuration.fetch("content") == JSON.generate(expected) &&
        !PolicyVersion.exists?(kind: "equipment", version: "2")
      previous = Journeys::ProductionPolicy.listing_configurations(original).values.index_by(&:code)
      abort "Active guidance differs from v1" unless previous.keys.sort == expected[:rules].keys.sort &&
        previous.all? { |code, config| config.category.code == code && config.guidance_policy.configuration["content"] == JSON.generate(rules.fetch(code)) }
      areas = ServiceArea.where(policy_id: original.id, donor_eligible: true, recipient_eligible: true)
      abort "Coverage differs from v1" unless areas.order(:zip_code).pluck(:zip_code, :city, :county) == rows.map { |row| row.values_at("zip_code", "town", "county") }
    elsif EquipmentConfiguration.exists? || ServiceArea.exists?
      abort "Unexpected existing configuration"
    end
    policy = install_policy(actor, "equipment", manifest, version: "2")
    rules.each do |code, guidance|
      category = Category.find_by!(code: code)
      guide = previous[code]&.guidance_policy || install_policy(actor, "guidance_#{code}", guidance)
      EquipmentConfiguration.create!(policy_id: policy.id, category_id: category.id, code: code, allowed: true, guidance_policy_id: guide.id)
      Journeys::ProductionPolicy.configuration!(policy, category.id)
    end
    ServiceArea.insert_all!(rows.map do |row|
      {policy_id: policy.id, zip_code: row.fetch("zip_code"), city: row.fetch("town"),
       county: row.fetch("county"), donor_eligible: true, recipient_eligible: true}
    end)
    areas = ServiceArea.where(policy_id: policy.id, donor_eligible: true, recipient_eligible: true)
    raise "Area mismatch" unless areas.order(:zip_code).pluck(:zip_code, :city, :county) == rows.map { |r| r.values_at("zip_code","town","county") }
    raise "ZIP mismatch" unless Journeys::ProductionPolicy.area!(policy, "94552").city == "Castro Valley"
    begin
      Journeys::ProductionPolicy.area!(policy, "00000")
      raise "Unexpected ZIP accepted"
    rescue Journeys::Error
      # Expected rejection
    end
    puts "Checked #{areas.count} ZIPs and #{rules.size} categories"
    raise ActiveRecord::Rollback unless commit
    puts "Policy ID #{policy.id}"
  end
  puts(commit ? "Committed" : "Rolled back")
end

checks = {
  "walkers" => "Walkers including adult rollators. Check frames, locks, wheels and brakes where fitted.",
  "canes" => "Canes. Check tips and grips.",
  "shower_chairs" => "Shower chairs. Check seats and feet.",
  "commodes" => "Commodes. Check pans and supports.",
  "crutches" => "Crutches. Check pairs and adjustment pins.",
  "manual_wheelchairs" => "Manual wheelchairs including adult transport chairs. Check brakes, wheels and footrests.",
  "other" => "Other non-powered mobility or accessibility aids only. Require a specific type and donor confirmation. Reject powered, unrelated or prohibited items. Check stability, supports, moving parts, locks, mounting and manufacturer instructions where applicable. Reclassify and use the named category guidance when appropriate."
}
rules = checks.transform_values do |check|
  "#{check} Exclude powered equipment. Review visible damage, missing parts, cleaning, dimensions, fit, manufacturer limits and recall clearance. FreeDME does not inspect or certify equipment or provide clinical advice, transport, repair, assembly or guaranteed returns."
end
configure_equipment(actor, rows, rules, digest)
