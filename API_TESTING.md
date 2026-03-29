# API Testing Examples

Quick reference for testing the Coupon Redemption Service API endpoints.

## Base URL
```
http://localhost:3000
```

## Test Data Setup

First, seed the database with sample data:
```bash
rails db:seed
```

This creates:
- **Users**: IDs 1-5 (alice@example.com, bob@example.com, etc.)
- **Coupons**: IDs 1-3
  - ID 1: SUMMER2024 (limit: 10)
  - ID 2: BLACK_FRIDAY (limit: 50)
  - ID 3: CYBER_MONDAY (limit: 100)

## API Endpoints

### 1. Create Coupon Redemption

**URL**: `POST /api/redeem`

**Request Headers**:
```
Content-Type: application/json
```

**Request Body**:
```json
{
  "user_id": 1,
  "coupon_id": 1,
  "idempotency_key": "unique-key-here"
}
```

**Success Response** (202):
```json
{
  "status": "queued",
  "redemption_id": 1
}
```

---

## Testing Scenarios

### Scenario 1: Basic Redemption Request

**cURL**:
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 1,
    "idempotency_key": "request-uuid-001"
  }'
```

**Expected Response**:
```json
{
  "status": "queued",
  "redemption_id": 1
}
```

**Check Job Status**:
```bash
# Visit Sidekiq Web UI
open http://localhost:3000/sidekiq

# Or check in Rails console
rails console
> CouponRedemption.find(1).status
=> "success"  # or "failed" if coupon limit reached
> Coupon.find(1).redeemed_count
=> 1
```

---

### Scenario 2: Idempotency Test (Duplicate Prevention)

**First Request** (succeeds):
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 2,
    "coupon_id": 2,
    "idempotency_key": "idempotency-test-key"
  }'
```

**Response** (202):
```json
{
  "status": "queued",
  "redemption_id": 2
}
```

**Second Request** (same idempotency key, should be rejected):
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 2,
    "coupon_id": 2,
    "idempotency_key": "idempotency-test-key"
  }'
```

**Response** (409 Conflict):
```json
{
  "error": "Duplicate request"
}
```

**Verification**:
```bash
# Only one redemption should exist
rails console
> CouponRedemption.where(idempotency_key: 'idempotency-test-key').count
=> 1
```

---

### Scenario 3: Coupon Limit Reached

Test when coupon limit is exceeded.

**Setup**: Create redemptions until limit reached
```bash
# SUMMER2024 has limit of 10
# Create 10 successful redemptions

for i in {1..10}; do
  curl -X POST http://localhost:3000/api/redeem \
    -H "Content-Type: application/json" \
    -d "{
      \"user_id\": 1,
      \"coupon_id\": 1,
      \"idempotency_key\": \"limit-test-$i\"
    }"
  sleep 0.1
done

# Wait for jobs to process (2-3 seconds)
sleep 3

# Verify 10 successes
rails console
> CouponRedemption.where(coupon_id: 1).where(status: 'success').count
=> 10
```

**11th Attempt** (should fail):
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 5,
    "coupon_id": 1,
    "idempotency_key": "limit-test-11"
  }'
```

**Response** (202 - job queued):
```json
{
  "status": "queued",
  "redemption_id": 11
}
```

**Check Status After Job Processes**:
```bash
rails console
> CouponRedemption.find(11).status
=> "failed"  # Limit reached

> Coupon.find(1).redeemed_count
=> 10  # Shouldn't exceed limit

> CouponRedemption.where(coupon_id: 1).group(:status).count
=> {"success"=>10, "failed"=>1}
```

---

### Scenario 4: Missing Parameters

**Request without user_id**:
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "coupon_id": 1,
    "idempotency_key": "missing-user"
  }'
```

**Response** (400 Bad Request):
```json
{
  "error": "Missing required parameters: user_id"
}
```

**Request without idempotency_key**:
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 1
  }'
```

**Response** (400 Bad Request):
```json
{
  "error": "Missing required parameters: idempotency_key"
}
```

---

### Scenario 5: Invalid User/Coupon IDs

**Request with non-existent user**:
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 999,
    "coupon_id": 1,
    "idempotency_key": "invalid-user"
  }'
```

**Response** (202 - job queued, but fails during processing):
```json
{
  "status": "queued",
  "redemption_id": 12
}
```

**Job fails** (record not found during processing - see Sidekiq Web UI for error).

---

### Scenario 6: Concurrent Requests (Load Test)

Test system's ability to handle concurrent requests safely.

**Bash Script**:
```bash
#!/bin/bash
COUPON_ID=3  # CYBER_MONDAY with limit 100
NUM_REQUESTS=120

echo "Starting $NUM_REQUESTS concurrent requests..."

for i in $(seq 1 $NUM_REQUESTS); do
  curl -X POST http://localhost:3000/api/redeem \
    -H "Content-Type: application/json" \
    -d "{
      \"user_id\": $((i % 5 + 1)),
      \"coupon_id\": $COUPON_ID,
      \"idempotency_key\": \"concurrent-test-$i\"
    }" \
    -s &  # Run in background
done

wait
echo "All requests sent. Waiting for job processing..."
sleep 5

# Verify results
rails console << 'EOF'
coupon = Coupon.find(3)
puts "Coupon redeemed_count: #{coupon.redeemed_count}"
puts "Expected: 100 (exactly at limit, never exceeded)"

successes = CouponRedemption.where(coupon_id: 3, status: 'success').count
failures = CouponRedemption.where(coupon_id: 3, status: 'failed').count
puts "Successful: #{successes}"
puts "Failed: #{failures}"
puts "Total: #{successes + failures}"

# Verify no race condition
if coupon.redeemed_count == 100 && successes == 100 && failures == 20
  puts "✅ PASSED: Concurrency handled correctly"
else
  puts "❌ FAILED: Data integrity issue detected"
end
EOF
```

**Expected Result**:
```
Coupon redeemed_count: 100
Successful: 100
Failed: 20
Total: 120

✅ PASSED: Concurrency handled correctly
```

---

### Scenario 7: Retry Logic

Test automatic job retries on failure.

**Setup**: Temporarily stop Sidekiq after queuing a job
```bash
# Terminal 1: Make request
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 2,
    "idempotency_key": "retry-test-key"
  }'
# Returns: {"status":"queued","redemption_id":X}

# Terminal 2: Stop Sidekiq (Ctrl+C)

# Check status in console
rails console
> CouponRedemption.find_by(idempotency_key: 'retry-test-key').status
=> "pending"  # Still pending, not processed

# Terminal 2: Restart Sidekiq
bundle exec sidekiq

# Terminal 1: Check again after 5 seconds
sleep 5
rails console
> CouponRedemption.find_by(idempotency_key: 'retry-test-key').status
=> "success"  # Status updated after job retry
```

---

## Response Status Codes

| Code | Meaning | Example |
|------|---------|---------|
| 202 | Accepted - Job queued | First valid request |
| 400 | Bad Request | Missing parameters |
| 409 | Conflict | Duplicate idempotency_key |
| 422 | Unprocessable Entity | Invalid data (wrong type) |
| 500 | Server Error | Unexpected error in processing |

---

## Monitoring & Debugging

### View All Redemptions
```bash
rails console
> CouponRedemption.all.map { |r| [r.id, r.user_id, r.coupon_id, r.status, r.idempotency_key] }
```

### Check Coupon Status
```bash
rails console
> coupon = Coupon.find(1)
> coupon.redeemable?              # => true if redeemed_count < limit
> coupon.coupon_redemptions.count # => total redemptions (success+failed)
> coupon.coupon_redemptions.pluck(:status).tally  # => {"success"=>10, "failed"=>2}
```

### Monitor Sidekiq Queue
```bash
# Visit in browser (while running)
http://localhost:3000/sidekiq

# Or check via console
rails console
> require 'sidekiq/api'
> Sidekiq::Stats.new.to_h  # Queue stats
```

### View Logs
```bash
# Real-time logs
tail -f log/development.log

# Search for specific redemption
grep "redemption_id" log/development.log

# View only errors
grep "ERROR" log/development.log
```

---

## Postman Collection (JSON)

Save as `Coupon-Service.postman_collection.json`:

```json
{
  "info": {
    "name": "Coupon Redemption Service",
    "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
  },
  "item": [
    {
      "name": "Create Redemption",
      "request": {
        "method": "POST",
        "url": "http://localhost:3000/api/redeem",
        "header": [
          {"key": "Content-Type", "value": "application/json"}
        ],
        "body": {
          "mode": "raw",
          "raw": "{\"user_id\": 1, \"coupon_id\": 1, \"idempotency_key\": \"{{$randomUUID}}\"}"
        }
      }
    }
  ]
}
```

Import into Postman: File → Import → paste JSON

---

## Command Line Testing (Ruby)

Create `test_api.rb`:

```ruby
#!/usr/bin/env ruby
require 'net/http'
require 'json'

class CouponServiceTester
  BASE_URL = 'http://localhost:3000'

  def test_basic_redemption
    puts "Testing basic redemption..."
    response = post_redeem(user_id: 1, coupon_id: 1, idempotency_key: "test-#{Time.now.to_i}")
    puts "Response: #{response.body}"
  end

  def test_duplicate_request
    puts "Testing duplicate request (idempotency)..."
    key = "duplicate-test-#{Time.now.to_i}"
    response1 = post_redeem(user_id: 2, coupon_id: 2, idempotency_key: key)
    puts "First: #{response1.code}"
    
    response2 = post_redeem(user_id: 2, coupon_id: 2, idempotency_key: key)
    puts "Second (should be 409): #{response2.code}"
  end

  private

  def post_redeem(user_id:, coupon_id:, idempotency_key:)
    uri = URI("#{BASE_URL}/api/redeem")
    http = Net::HTTP.new(uri.host, uri.port)
    request = Net::HTTP::Post.new(uri.path)
    request['Content-Type'] = 'application/json'
    request.body = JSON.generate({
      user_id: user_id,
      coupon_id: coupon_id,
      idempotency_key: idempotency_key
    })
    http.request(request)
  end
end

tester = CouponServiceTester.new
tester.test_basic_redemption
tester.test_duplicate_request
```

Run: `ruby test_api.rb`

---

## Summary of Test Flows

1. **Happy Path**: Request → Queue → Process → Success
2. **Idempotency**: Duplicate key → 409 Conflict
3. **Limits**: Hit coupon limit → Job processes → Status "failed"
4. **Concurrency**: 100+ parallel requests → Exactly 100 succeed, rest fail
5. **Retries**: Sidekiq auto-retries on failure with backoff
