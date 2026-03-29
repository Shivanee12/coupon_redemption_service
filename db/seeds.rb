# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).

puts "Seeding database..."

# Clear existing data (comment out if you want idempotent behavior)
# CouponRedemption.delete_all
# Coupon.delete_all
# User.delete_all

# Create sample users (use find_or_create to be idempotent)
users = [
  User.find_or_create_by!(email: 'alice@example.com'),
  User.find_or_create_by!(email: 'bob@example.com'),
  User.find_or_create_by!(email: 'charlie@example.com'),
  User.find_or_create_by!(email: 'diana@example.com'),
  User.find_or_create_by!(email: 'eve@example.com')
]

puts "✓ Created/found #{users.count} users"

# Create sample coupons with different limits
coupons = [
  Coupon.find_or_create_by!(code: 'SUMMER2024') { |c| c.limit = 10; c.redeemed_count = 0 },
  Coupon.find_or_create_by!(code: 'BLACK_FRIDAY') { |c| c.limit = 50; c.redeemed_count = 0 },
  Coupon.find_or_create_by!(code: 'CYBER_MONDAY') { |c| c.limit = 100; c.redeemed_count = 0 }
]

puts "✓ Created/found #{coupons.count} coupons"

puts "\n✅ Seeding complete!"
puts "\nUser IDs: #{users.map(&:id).join(', ')}"
puts "Coupon IDs: #{coupons.map(&:id).join(', ')}"
puts "\nYou can now test the API:"
puts "  POST /api/redeem with user_id, coupon_id, and a unique idempotency_key"
puts "\nExample:"
puts "  curl -X POST http://localhost:3000/api/redeem \\"
puts "    -H 'Content-Type: application/json' \\"
puts "    -d '{\"user_id\": #{users.first.id}, \"coupon_id\": #{coupons.first.id}, \"idempotency_key\": \"test-key-1\"}'"
