class RedemptionJob < ApplicationJob
  queue_as :default

  # Automatic retry with exponential backoff: 5s, 10s, 15s
  # Fails permanently after 3 attempts
  retry_on StandardError, wait: 5.seconds, attempts: 3

  # Discard job if the redemption record no longer exists (avoid orphaned jobs)
  discard_on ActiveJob::DeserializationError

  def perform(redemption_id)
    redemption = CouponRedemption.find(redemption_id)
    coupon = redemption.coupon

    Rails.logger.info("Processing redemption: ID=#{redemption_id}, User=#{redemption.user_id}, Coupon=#{coupon.id}")

    # Use transaction + pessimistic lock to prevent race conditions
    # coupon.lock! ensures only one job can modify this coupon at a time
    Coupon.transaction do
      coupon.lock!

      if coupon.redeemable?
        coupon.increment!(:redeemed_count)
        redemption.update!(status: "success")
        Rails.logger.info("Redemption succeeded: ID=#{redemption_id}, New count=#{coupon.redeemed_count}")
      else
        redemption.update!(status: "failed")
        Rails.logger.warn("Redemption failed - limit reached: ID=#{redemption_id}, Limit=#{coupon.limit}")
      end
    end
  rescue ActiveRecord::RecordNotFound
    Rails.logger.error("Redemption record not found: ID=#{redemption_id}")
    # Don't retry if record doesn't exist
    discard_job
  rescue => e
    Rails.logger.error("Redemption job error (will retry): ID=#{redemption_id}, Error=#{e.message}")
    raise
  end
end
