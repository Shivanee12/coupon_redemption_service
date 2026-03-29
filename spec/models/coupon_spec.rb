require 'rails_helper'

RSpec.describe Coupon, type: :model do
  describe 'validations' do
    it 'is valid with valid attributes' do
      coupon = Coupon.new(code: 'TEST10', limit: 10, redeemed_count: 0)
      expect(coupon).to be_valid
    end

    it 'is invalid with negative limit' do
      coupon = Coupon.new(code: 'TEST10', limit: -1, redeemed_count: 0)
      expect(coupon).not_to be_valid
      expect(coupon.errors[:limit]).to include('must be greater than 0')
    end

    it 'is invalid with negative redeemed_count' do
      coupon = Coupon.new(code: 'TEST10', limit: 10, redeemed_count: -1)
      expect(coupon).not_to be_valid
      expect(coupon.errors[:redeemed_count]).to include('must be greater than or equal to 0')
    end
  end

  describe '#redeemable?' do
    it 'returns true when redeemed_count < limit' do
      coupon = Coupon.new(limit: 10, redeemed_count: 5)
      expect(coupon.redeemable?).to be true
    end

    it 'returns false when redeemed_count >= limit' do
      coupon = Coupon.new(limit: 10, redeemed_count: 10)
      expect(coupon.redeemable?).to be false
    end

    it 'returns false when redeemed_count > limit' do
      coupon = Coupon.new(limit: 10, redeemed_count: 15)
      expect(coupon.redeemable?).to be false
    end
  end
end