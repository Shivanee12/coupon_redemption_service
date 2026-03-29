class CreateCouponRedemptions < ActiveRecord::Migration[8.1]
  def change
    create_table :coupon_redemptions do |t|
      t.references :user, null: false, foreign_key: true
      t.references :coupon, null: false, foreign_key: true
      t.string :idempotency_key
      t.string :status

      t.timestamps
    end

    # Add unique index on idempotency_key to prevent duplicate requests
    add_index :coupon_redemptions, :idempotency_key, unique: true
    
    # Add unique index on user_id and coupon_id to prevent duplicate redemptions by same user
    add_index :coupon_redemptions, [:user_id, :coupon_id], unique: true
  end
end
