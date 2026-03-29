module Api
  class RedemptionsController < ApplicationController
    skip_forgery_protection # Allow API requests without CSRF token
    before_action :validate_params, only: :create

    # POST /api/redeem
    # Creates a coupon redemption request and queues it for processing
    # 
    # Parameters:
    #   user_id (required): ID of the user
    #   coupon_id (required): ID of the coupon
    #   idempotency_key (required): Unique identifier for this request (prevents duplicates)
    #
    # Returns:
    #   202 Accepted: {"status": "queued"} - Request accepted for processing
    #   409 Conflict: {"error": "Duplicate request"} - Idempotency key already used
    #   400 Bad Request: {"error": "..."} - Missing or invalid parameters
    def create
      begin
        redemption = CouponRedemption.create!(
          user_id: params[:user_id],
          coupon_id: params[:coupon_id],
          idempotency_key: params[:idempotency_key],
          status: :pending
        )

        # Enqueue background job for async processing
        RedemptionJob.perform_later(redemption.id)

        Rails.logger.info("Redemption queued: ID=#{redemption.id}, User=#{params[:user_id]}, Coupon=#{params[:coupon_id]}")

        render json: { status: "queued", redemption_id: redemption.id }, status: :accepted
      rescue ActiveRecord::RecordInvalid => e
        if e.message.include?("Idempotency key has already been taken")
          Rails.logger.warn("Duplicate redemption request: #{params[:idempotency_key]}")
          render json: { error: "Duplicate request" }, status: :conflict
        else
          render json: { error: e.message }, status: :unprocessable_entity
        end
      rescue ActiveRecord::RecordNotUnique => e
        if e.message.include?("index_coupon_redemptions_on_user_id_and_coupon_id")
          Rails.logger.warn("User already redeemed this coupon: User=#{params[:user_id]}, Coupon=#{params[:coupon_id]}")
          render json: { error: "Coupon already redeemed by this user" }, status: :conflict
        else
          render json: { error: "Duplicate request" }, status: :conflict
        end
      rescue StandardError => e
        Rails.logger.error("Redemption creation error: #{e.message}")
        render json: { error: "Internal server error" }, status: :internal_server_error
      end
    end

    private

    def validate_params
      required_params = [:user_id, :coupon_id, :idempotency_key]
      missing = required_params.reject { |p| params.key?(p) }

      if missing.any?
        render json: { error: "Missing required parameters: #{missing.join(', ')}" }, status: :bad_request
      end
    end
  end
end
