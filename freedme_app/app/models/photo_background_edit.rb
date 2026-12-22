class PhotoBackgroundEdit < ApplicationRecord
  self.table_name = 'freedme.photo_background_edits'
  belongs_to :listing_photo
end
