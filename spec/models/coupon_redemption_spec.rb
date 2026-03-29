require 'rails_helper'

RSpec.describe CouponRedemption, type: :model do
  let(:user) { User.create!(email: 'test@example.com') }
  let(:coupon) { Coupon.create!(code: 'TEST10', limit: 10, redeemed_count: 0) }

  describe 'validations' do
    it 'is valid with valid attributes' do
      redemption = CouponRedemption.new(
        user: user,
        coupon: coupon,
        idempotency_key: 'unique-key-123',
        status: :pending
      )
      expect(redemption).to be_valid
    end

    it 'is invalid without idempotency_key' do
      redemption = CouponRedemption.new(user: user, coupon: coupon, status: :pending)
      expect(redemption).not_to be_valid
      expect(redemption.errors[:idempotency_key]).to include("can't be blank")
    end

    it 'is invalid with duplicate idempotency_key' do
      CouponRedemption.create!(user: user, coupon: coupon, idempotency_key: 'duplicate-key', status: :pending)
      redemption = CouponRedemption.new(user: user, coupon: coupon, idempotency_key: 'duplicate-key', status: :pending)
      expect(redemption).not_to be_valid
      expect(redemption.errors[:idempotency_key]).to include('has already been taken')
    end

    it 'is invalid with duplicate user and coupon combination' do
      CouponRedemption.create!(user: user, coupon: coupon, idempotency_key: 'key1', status: :success)
      redemption = CouponRedemption.new(user: user, coupon: coupon, idempotency_key: 'key2', status: :pending)
      expect { redemption.save! }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe 'enums' do
    it 'has correct status enum values' do
      expect(CouponRedemption.statuses).to eq({
        'pending' => 'pending',
        'success' => 'success',
        'failed' => 'failed'
      })
    end
  end

  describe 'associations' do
    it 'belongs to user' do
      association = CouponRedemption.reflect_on_association(:user)
      expect(association.macro).to eq(:belongs_to)
    end

    it 'belongs to coupon' do
      association = CouponRedemption.reflect_on_association(:coupon)
      expect(association.macro).to eq(:belongs_to)
    end
  end
end