class AddOtherEquipmentType < ActiveRecord::Migration[8.0]
  def change
    add_column "freedme.listing_revisions", :other_equipment_type, :string, limit: 80
  end
end
