require 'rails_helper'

RSpec.describe RedemptionJob, type: :job do
  let(:user) { User.create!(email: 'test@example.com') }
  let(:coupon) { Coupon.create!(code: 'TEST10', limit: 10, redeemed_count: 0) }
  let(:redemption) { CouponRedemption.create!(user: user, coupon: coupon, idempotency_key: 'test-key', status: :pending) }

  describe '#perform' do
    context 'when coupon is redeemable' do
      it 'increments coupon redeemed_count' do
        expect {
          RedemptionJob.perform_now(redemption.id)
        }.to change { coupon.reload.redeemed_count }.by(1)
      end

      it 'updates redemption status to success' do
        RedemptionJob.perform_now(redemption.id)
        expect(redemption.reload.status).to eq('success')
      end
    end

    context 'when coupon limit is reached' do
      let(:full_coupon) { Coupon.create!(code: 'FULL10', limit: 10, redeemed_count: 10) }
      let(:failed_redemption) { CouponRedemption.create!(user: user, coupon: full_coupon, idempotency_key: 'fail-key', status: :pending) }

      it 'does not increment redeemed_count' do
        expect {
          RedemptionJob.perform_now(failed_redemption.id)
        }.not_to change { full_coupon.reload.redeemed_count }
      end

      it 'updates redemption status to failed' do
        RedemptionJob.perform_now(failed_redemption.id)
        expect(failed_redemption.reload.status).to eq('failed')
      end
    end

    context 'with concurrent redemptions' do
      it 'handles race conditions with pessimistic locking' do
        # Create multiple redemptions for the same coupon
        redemption2 = CouponRedemption.create!(user: User.create!(email: 'test2@example.com'), coupon: coupon, idempotency_key: 'key2', status: :pending)

        # Run both jobs - they should not interfere with each other
        thread1 = Thread.new { RedemptionJob.perform_now(redemption.id) }
        thread2 = Thread.new { RedemptionJob.perform_now(redemption2.id) }

        thread1.join
        thread2.join

        coupon.reload
        expect(coupon.redeemed_count).to eq(2)
        expect(redemption.reload.status).to eq('success')
        expect(redemption2.reload.status).to eq('success')
      end
    end
  end

  describe 'job configuration' do
    it 'is queued as default' do
      expect(RedemptionJob.queue_name).to eq('default')
    end
  end
end