# FR017, NFR004. Anonymous counters only. No event or visitor rows.
class CreateReportCheckpoints < ActiveRecord::Migration[8.1]
  def change
    create_table "freedme.report_checkpoints", id: false do |t|
      t.datetime :cutoff, null: false, primary_key: true
      t.jsonb :totals, null: false
    end
  end
end
