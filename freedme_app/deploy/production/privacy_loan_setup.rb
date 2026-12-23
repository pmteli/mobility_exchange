# FR020-022, FR036, DEC01/03/06. Initial install only. Run via bin/rails runner -.
abort "Production only" unless Rails.env.production? && Journeys::Support.production? && !Journeys::Support.test_tools?
abort "Wrong database" unless ApplicationRecord.connection.select_value("SELECT current_database()") == "freedme_production"
actor = StaffCredential.find_by!(username: ENV.fetch("APPROVER")).account
Journeys::Support.active!(actor)
abort "Administrator required" unless AccountRole.exists?(account_id: actor.id, role: "administrator")
Journeys::ProductionPolicy.equipment!
abort "Check timezone" unless Time.zone.tzinfo.name == "America/Los_Angeles"
raise "Missing backup" unless Privacy::ManagedBackup.status.fetch(:count).positive?
privacy_text = Rails.root.join("public/coming-soon/privacy.html").read
abort "Review current notice" unless Digest::SHA256.hexdigest(privacy_text) == "e1faa1b03d07e627d51cc029c2c6a0d8eddc9adc3ea6148b748bbcaa9a3614cb"
privacy = {
  notice_snapshot: privacy_text, scope: "Gifts and loans. Requester including caregiver uses their own government ID.",
  disclosure: "Submitting a request authorizes the named donor to see only confirmed name and ZIP for up to 30 days. Stop at cancellation or retention end if earlier.",
  document: "JPEG or PNG. Delete source image at seven days or retention end, whichever comes first. Exclude from backups.",
  retention_end: "Gift at either participant confirmation or seven days after agreed pickup, whichever comes first. Loan at either participant return confirmation.",
  erasure: "Preserve other participants' records. Omit unreviewed free text and photos from reporting."
}
collect = {"enable" => true, "stage" => false}.fetch(ENV.fetch("PRIVACY_MODE"))
lend = {"manual" => true, "stage" => false}.fetch(ENV.fetch("LOAN_MODE"))
abort "Loans require identity collection" if lend && !collect
loan = {
  timezone: "America/Los_Angeles", proposed_start: "Request date", possession: "Actual handoff",
  due: "End of the donor's Loan Until date, Pacific time. Pickup must be on or before that date.",
  return: "Either participant confirms return. No automatic extension or reopening.",
  dispute_handling: lend ? "Manual through inquiry@mobilityexchange.org" : "Pending review"
}
manifest = Digest::SHA256.hexdigest(JSON.generate([actor.id,privacy,loan,collect,lend]))
puts "Manifest #{manifest}"
apply = ENV["APPROVED_MANIFEST"] == manifest
ApplicationRecord.transaction do
  controls = PilotControl.lock.first!
  raise "Existing configuration" if controls.loans_enabled? || controls.evidence_collection_enabled? ||
    controls.privacy_policy_id || controls.loan_policy_id || PolicyVersion.exists?(kind: %w[privacy loan])
  raise "Review existing records" if Exchange.exists? || Listing.exists? || IdentityDocumentUpload.exists?
  create = lambda do |kind, content, approved|
    raw = JSON.generate(content)
    now = Time.current
    policy = PolicyVersion.create!(kind: kind, version: "1", content_sha256: Digest::SHA256.hexdigest(raw),
      content_object_key: "db://freedme/policy_versions/#{kind}/1/configuration/content",
      configuration: {content: raw}, approved_by: approved ? actor.id : nil,
      approved_at: approved ? now : nil, effective_at: approved ? now : nil)
    Journeys::Support.audit(actor, approved ? "policy_approved" : "policy_staged", policy)
    policy
  end
  privacy_policy = create.call("privacy", privacy, collect)
  loan_policy = create.call("loan", loan, lend)
  controls.update!(privacy_policy_id: privacy_policy.id, loan_policy_id: loan_policy.id,
    evidence_collection_enabled: collect, loans_enabled: lend)
  controls.reload
  raise "Switch mismatch" unless controls.evidence_collection_enabled? == collect && controls.loans_enabled? == lend
  {privacy: [collect, -> { Journeys::ProductionPolicy.privacy! }],
   loan: [lend, -> { Journeys::ProductionPolicy.check_loan!("loan") }]}.each do |kind, (enabled, check)|
    begin
      check.call
      raise "Unexpected activation" unless enabled
    rescue Journeys::Error
      raise if enabled
    end
    puts "#{kind} enabled=#{enabled}"
  end
  raise ActiveRecord::Rollback unless apply
end
puts(apply ? "Committed" : "Rolled back")
