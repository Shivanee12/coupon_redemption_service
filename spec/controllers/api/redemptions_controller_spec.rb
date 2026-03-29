require 'rails_helper'

RSpec.describe Api::RedemptionsController, type: :controller do
  let(:user) { User.create!(email: 'test@example.com') }
  let(:coupon) { Coupon.create!(code: 'TEST10', limit: 10, redeemed_count: 0) }

  describe 'POST #create' do
    context 'with valid parameters' do
      let(:valid_params) do
        {
          user_id: user.id,
          coupon_id: coupon.id,
          idempotency_key: 'unique-test-key'
        }
      end

      it 'creates a new coupon redemption' do
        expect {
          post :create, params: valid_params, format: :json
        }.to change(CouponRedemption, :count).by(1)
      end

      it 'enqueues a redemption job' do
        expect {
          post :create, params: valid_params, format: :json
        }.to have_enqueued_job(RedemptionJob)
      end

      it 'returns accepted status' do
        post :create, params: valid_params, format: :json
        expect(response).to have_http_status(:accepted)
      end

      it 'returns redemption id in response' do
        post :create, params: valid_params, format: :json
        json_response = JSON.parse(response.body)
        expect(json_response).to have_key('redemption_id')
        expect(json_response['status']).to eq('queued')
      end
    end

    context 'with duplicate idempotency key' do
      before do
        CouponRedemption.create!(
          user: user,
          coupon: coupon,
          idempotency_key: 'duplicate-key',
          status: :pending
        )
      end

      it 'does not create a new redemption' do
        expect {
          post :create, params: {
            user_id: user.id,
            coupon_id: coupon.id,
            idempotency_key: 'duplicate-key'
          }, format: :json
        }.not_to change(CouponRedemption, :count)
      end

      it 'returns conflict status' do
        post :create, params: {
          user_id: user.id,
          coupon_id: coupon.id,
          idempotency_key: 'duplicate-key'
        }, format: :json
        expect(response).to have_http_status(:conflict)
      end

      it 'returns duplicate request error' do
        post :create, params: {
          user_id: user.id,
          coupon_id: coupon.id,
          idempotency_key: 'duplicate-key'
        }, format: :json
        json_response = JSON.parse(response.body)
        expect(json_response['error']).to eq('Duplicate request')
      end
    end

    context 'with already redeemed coupon by user' do
      before do
        CouponRedemption.create!(
          user: user,
          coupon: coupon,
          idempotency_key: 'previous-key',
          status: :success
        )
      end

      it 'returns conflict status' do
        post :create, params: {
          user_id: user.id,
          coupon_id: coupon.id,
          idempotency_key: 'new-key'
        }, format: :json
        expect(response).to have_http_status(:conflict)
      end

      it 'returns coupon already redeemed error' do
        post :create, params: {
          user_id: user.id,
          coupon_id: coupon.id,
          idempotency_key: 'new-key'
        }, format: :json
        json_response = JSON.parse(response.body)
        expect(json_response['error']).to eq('Coupon already redeemed by this user')
      end
    end

    context 'with invalid parameters' do
      it 'returns bad request for missing parameters' do
        post :create, params: {}, format: :json
        expect(response).to have_http_status(:bad_request)
      end

      it 'returns unprocessable entity for invalid user_id' do
        post :create, params: {
          user_id: 99999,
          coupon_id: coupon.id,
          idempotency_key: 'test-key'
        }, format: :json
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end
end