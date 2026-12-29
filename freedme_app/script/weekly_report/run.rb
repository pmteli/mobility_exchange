require_relative "report"
abort "Production SES required" unless Rails.env.production? && Journeys::Support.production? &&
  ENV["EMAIL_PROVIDER"] == "ses" && ActionMailer::Base.delivery_method == :smtp &&
  ActionMailer::Base.perform_deliveries && ActionMailer::Base.raise_delivery_errors

report = WeeklyActivityReport.new
if ENV["WEEKLY_SEND"] == "1"
  report.deliver!
  puts "Weekly delivery complete for #{report.finish.to_date}"
else
  rows = report.rows
  workbook = report.workbook(rows)
  staff = report.staff.map { |member| report.address(member).downcase }.uniq
  abort "No eligible recipients" if staff.empty?
  puts "Preview only. #{report.period}. #{rows.size} rows, #{workbook.bytesize} bytes, #{staff.size} staff inboxes."
end
