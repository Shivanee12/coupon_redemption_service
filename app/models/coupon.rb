class Coupon < ApplicationRecord
  validates :code, presence: true, uniqueness: true
  validates :limit, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validates :redeemed_count, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  
  has_many :coupon_redemptions, dependent: :destroy
  has_many :users, through: :coupon_redemptions
  
  # Check if coupon can still be redeemed
  def redeemable?
    redeemed_count < limit
  end
end
