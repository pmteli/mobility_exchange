require "test_helper"
require Rails.root.join("db/seeds/journeys")
require Rails.root.join("script/weekly_report/report")

class WeeklyReportTest < ActiveSupport::TestCase
  test "Pacific boundaries stay adjacent during daylight saving transitions" do
    zone = WeeklyActivityReport::ZONE
    [[3, 8, 167], [11, 1, 169]].each do |month, day, hours|
      cutoff = zone.local(2026, month, day, 20)
      report = WeeklyActivityReport.new(cutoff)
      assert_equal hours.hours.to_i, (report.finish - report.start).to_i
      assert_equal report.start, WeeklyActivityReport.new(cutoff - 1.second).finish
    end
  end

  test "approved items, signups and exchanges are counted on their own dates" do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    donor, recipient, moderator = [1,3,5].map { |i| Account.find(JourneySeeds.id(i)) }
    listing = Listing.find(JourneySeeds.id(1000))
    report = WeeklyActivityReport.new(Time.current + 1.week)
    account = Account.create!(display_name: "=1+1", public_locality: "Fremont", created_at: report.start)
    AccountRole.create!(account_id: account.id, role: "donor")
    AccountRole.create!(account_id: account.id, role: "recipient")
    assert_equal 1, report.rows.count { |row| row.last == "=1+1" }
    account.update!(created_at: report.finish)
    refute report.rows.any? { |row| row.last == "=1+1" }
    Journeys::Workflow.new(moderator).review!(listing.id, "approve", "Reviewed")
    exchange = Journeys::Workflow.new(recipient).request!(listing.id, consent: "1", outcome: "pass")
    Journeys::Workflow.new(recipient).change!(exchange.id, "cancel")
    rows = report.rows.select { |row| row[2] == exchange.revision.title }
    assert_equal ["Cancellations", "Equipment donated", "Equipment requested"], rows.map(&:second).sort
    assert_equal [donor.display_name, recipient.display_name, recipient.display_name], rows.find { |row| row[1]=="Cancellations" }.last(3)
    flow = Journeys::Workflow.new(donor)
    second = Journeys::Workflow.new(recipient).request!(listing.id, consent: "1", outcome: "pass")
    flow.change!(second.id, "approve", meeting_at: 2.days.from_now.strftime("%Y-%m-%dT12:00"), location: "Sample public library")
    pickup = HandoffProposal.find_by!(exchange_id: second.id)
    Journeys::Workflow.new(recipient).change!(second.id, "accept", proposal_id: pickup.id)
    refute report.rows.any? { |row| row[1]=="Confirmed pickups" && row[2]==exchange.revision.title }
    travel_to(pickup.meeting_at + 1.second) { flow.change!(second.id, "handoff") }
    assert_equal 1, report.rows.count { |row| row[1]=="Confirmed pickups" && row[2]==exchange.revision.title }
    cumulative = CumulativeActivity.new(report).activity
    assert_operator cumulative[:completed], :>=, 1
    assert_equal cumulative[:metrics]['Equipment donated'], cumulative[:offers].values.sum
    assert_equal cumulative[:metrics]['Equipment requested'], cumulative[:requests].values.sum
    assert report.workbook.start_with?("PK")
  end

  test "analytics use only the report week and evaluate open visits at cutoff" do
    report = WeeklyActivityReport.new
    visitor = AnalyticsVisitor.create!(token: SecureRandom.hex(8), consented: true, last_seen_at: Time.current)
    record = lambda do |visit, name, time|
      details = {category: "Walkers", offer: "both", keyword: true, total: 0, results: []} if name == "catalog_search"
      AnalyticsEvent.create!(analytics_visitor: visitor, name: name, page: "equipment", visit_key: visit,
        dedup_key: SecureRandom.hex(16), occurred_at: time, search_details: details)
    end
    first, second, third = Array.new(3) { SecureRandom.uuid }
    record.call(first,"catalog_search",report.start)
    record.call(first,"request_equipment_click",report.start+10.seconds)
    record.call(first,"catalog_search",report.start+30.seconds)
    record.call(second,"catalog_search",report.start+1.day)
    record.call(second,"request_submitted",report.start+1.day+1.minute)
    record.call(third,"catalog_search",report.finish-1.minute)
    record.call(third,"request_submitted",report.finish)
    record.call(third,"find_equipment_click",report.finish)
    data = report.analytics
    assert_equal [1,1,1,1], data[:visits]
    assert_equal 4, data[:searches].size
    assert_equal({"request_equipment_click"=>1},data[:clicks])
    assert_equal ["Walkers","Both","Yes",0,"No matches"], data[:searches].first.drop(1)
    assert report.workbook.include?("xl/drawings/charts/chart6.xml")
  end

  test "cumulative totals survive expiry and account for a visit across Sunday" do
    report = WeeklyActivityReport.new(WeeklyActivityReport::ZONE.local(2027,1,17,20))
    visitor = AnalyticsVisitor.create!(token: SecureRandom.hex(8), consented: true, last_seen_at: Time.current)
    log = lambda do |time, key, name|
      details = {category: 'Walkers', offer: 'gift', keyword: true, total: 0, results: []} if name == 'catalog_search'
      AnalyticsEvent.create!(analytics_visitor: visitor, name: name, page: 'equipment', visit_key: key,
        dedup_key: SecureRandom.uuid, occurred_at: time, search_details: details)
    end
    old, crossing, recent = Array.new(3) { SecureRandom.uuid }
    log.call(report.start-1.day,old,'catalog_search')
    log.call(report.start-1.minute,crossing,'catalog_search')
    log.call(report.start+1.minute,crossing,'request_submitted')
    log.call(report.start+1.day,recent,'catalog_search')
    log.call(report.finish,recent,'catalog_search')
    summary = CumulativeActivity.new(report)
    assert_no_difference('ReportCheckpoint.count') { summary.summary }
    totals = summary.summary(save: true)
    assert_equal [1,2,0,1], totals['visits']
    assert_equal 3, totals['searches']['Walkers']
    assert_equal 1, ReportCheckpoint.count
    refute_includes ReportCheckpoint.first.totals.to_json, visitor.id
    assert_equal totals, summary.summary(save: true)
    AnalyticsEvent.where('occurred_at < ?',report.start.utc).delete_all
    assert_equal totals, summary.summary
    assert report.workbook.include?('xl/drawings/charts/chart12.xml')
  end

  test "one spreadsheet per active staff account even with dual roles and repeated runs" do
    user = Staff::Provisioner.create!(email: "weekly@example.org", username: "weekly", password: "weekly-test-only", first_name: "Staff", last_name: "Test", role: "administrator")
    other = Staff::Provisioner.create!(email: "inactive@example.org", username: "inactive", password: "weekly-test-only", first_name: "Inactive", last_name: "Test", role: "moderator")
    other.account.update!(status: "restricted")
    report = WeeklyActivityReport.new
    assert_equal [user.account_id], report.staff.pluck(:account_id)
    assert_difference -> { ActionMailer::Base.deliveries.length }, 1 do
      2.times { report.deliver! }
    end
    msg = ActionMailer::Base.deliveries.last
    assert_equal ["weekly@example.org"], msg.to
    assert msg.attachments.first.decoded.start_with?("PK")
    other.account.update!(status: "active")
    AuditEvent.create!(entity_type: "Account", entity_id: other.account_id, reason_code: "weekly_#{report.finish.to_date.iso8601}",
      action: "weekly_sending", correlation_id: SecureRandom.uuid)
    assert_no_difference -> { ActionMailer::Base.deliveries.length } do
      assert_raises(RuntimeError) { report.deliver! }
    end
  end
end
