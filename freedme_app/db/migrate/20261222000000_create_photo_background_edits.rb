# FR006/FR008: moderator-only reversible presentation edits; original screening remains intact.
class CreatePhotoBackgroundEdits < ActiveRecord::Migration[8.0]
  def change
    create_table 'freedme.photo_background_edits', id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.uuid :listing_photo_id, null: false
      t.string :state, null: false, default: 'queued'
      t.boolean :applied, null: false, default: false
      t.binary :png_data
      t.datetime :started_at
      t.timestamps
    end
    add_index 'freedme.photo_background_edits', :listing_photo_id, unique: true
    add_foreign_key 'freedme.photo_background_edits', 'freedme.listing_photos', column: :listing_photo_id, on_delete: :cascade
    add_check_constraint 'freedme.photo_background_edits', "state IN ('queued','processing','ready','failed')", name: 'background_edit_state'
    add_check_constraint 'freedme.photo_background_edits', "(state = 'ready') = (png_data IS NOT NULL)", name: 'background_edit_result'
    add_check_constraint 'freedme.photo_background_edits', "NOT applied OR state = 'ready'", name: 'background_edit_applied'
    add_check_constraint 'freedme.photo_background_edits', "octet_length(png_data) <= 5242880", name: 'background_edit_size'
  end
end
