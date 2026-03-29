class CreateCoupons < ActiveRecord::Migration[8.1]
  def change
    create_table :coupons do |t|
      t.string :code
      t.integer :limit
      t.integer :redeemed_count

      t.timestamps
    end
  end
end
