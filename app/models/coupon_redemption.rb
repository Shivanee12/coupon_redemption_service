class CouponRedemption < ApplicationRecord
  belongs_to :user
  belongs_to :coupon

  validates :idempotency_key, presence: true, uniqueness: true

  enum :status, { pending: 'pending', success: 'success', failed: 'failed' }
end
