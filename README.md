# Coupon Redemption Service

A production-style Ruby on Rails microservice for processing coupon redemptions asynchronously. This service demonstrates real-world backend architecture with background job processing, idempotency, and concurrency safety.

## Features

- ✅ **Async Processing**: Sidekiq-powered background jobs for handling redemptions
- ✅ **Idempotency**: Unique idempotency keys prevent duplicate request processing
- ✅ **Concurrency Safe**: Pessimistic locking ensures accurate coupon counting under high load
- ✅ **Retry Logic**: Automatic retries with exponential backoff for transient failures
- ✅ **Status Tracking**: Monitor redemption progress (pending → success/failed)
- ✅ **API-First**: RESTful JSON API with proper HTTP status codes
- ✅ **Observability**: Comprehensive logging for debugging and monitoring

## Quick Start

### Prerequisites
- Ruby 3.1+ (using 3.2.2)
- PostgreSQL 9.3+
- Redis 6.0+ (for Sidekiq)

### Installation

```bash
# Clone and setup
git clone <repo>
cd coupon_redemption_service
bundle install

# Setup database
rails db:create db:migrate db:seed

# Start Redis (in separate terminal)
redis-server

# Start Sidekiq worker (in separate terminal)
bundle exec sidekiq

# Start Rails server
rails server
# Server runs at http://localhost:3000
# Sidekiq Web UI at http://localhost:3000/sidekiq
```

## Testing

### Automated Tests

The project includes comprehensive RSpec tests covering:

- **Model validations** (User, Coupon, CouponRedemption)
- **API endpoints** (success, error cases, idempotency)
- **Background jobs** (redemption processing, concurrency)
- **Database constraints** and error handling

Run tests:
```bash
bundle exec rspec
```

### API Testing with Postman

Import the Postman collection `Coupon_Redemption_Service_API.postman_collection.json` to test the API endpoints:

- **Success redemption**: 202 Accepted response
- **Duplicate idempotency**: 409 Conflict
- **Already redeemed**: 409 Conflict  
- **Invalid parameters**: 400 Bad Request
- **Load testing**: Multiple concurrent requests

Set the `base_url` variable to `http://localhost:3000` in Postman.

## API Documentation

### Create Coupon Redemption

**Endpoint**: `POST /api/redeem`

**Request** (JSON):
```json
{
  "user_id": 1,
  "coupon_id": 2,
  "idempotency_key": "order-12345-v1"
}
```

**Parameters**:
- `user_id` (required, integer): The ID of the user redeeming the coupon
- `coupon_id` (required, integer): The ID of the coupon to redeem
- `idempotency_key` (required, string): Unique identifier for this request (prevents duplicates)
  - Example: `order-id-timestamp` or `request-uuid`

**Success Response** (202 Accepted):
```json
{
  "status": "queued",
  "redemption_id": 42
}
```

**Duplicate Request** (409 Conflict):
```json
{
  "error": "Duplicate request"
}
```

**Parameters Missing** (400 Bad Request):
```json
{
  "error": "Missing required parameters: user_id, coupon_id"
}
```

### Example Requests

**Using curl**:
```bash
# First request
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 1,
    "idempotency_key": "request-uuid-123"
  }'

# Duplicate request (returns 409)
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 1,
    "idempotency_key": "request-uuid-123"
  }'
```

**Using Ruby**:
```ruby
require 'net/http'
require 'json'

uri = URI('http://localhost:3000/api/redeem')
http = Net::HTTP.new(uri.host, uri.port)
request = Net::HTTP::Post.new(uri.path, { 'Content-Type' => 'application/json' })
request.body = JSON.generate({
  user_id: 1,
  coupon_id: 1,
  idempotency_key: 'unique-key-' + Time.now.to_i.to_s
})

response = http.request(request)
puts response.body
```

## Architecture

### Data Model

```
User
  ├─ has_many :coupon_redemptions
  └─ has_many :coupons (through redemptions)

Coupon
  ├─ has_many :coupon_redemptions
  ├─ has_many :users (through redemptions)
  └─ redeemable? → redeemed_count < limit

CouponRedemption (join model)
  ├─ belongs_to :user
  ├─ belongs_to :coupon
  ├─ status: pending, success, failed
  └─ idempotency_key: unique
```

### Request Flow

```
1. Client sends POST /api/redeem with idempotency_key
   ↓
2. Controller validates params, creates CouponRedemption record
   ├─ If idempotency_key exists → return 409 Conflict
   └─ If successful → enqueue job, return 202 Accepted
   ↓
3. RedemptionJob processed by Sidekiq worker
   ├─ Lock coupon (pessimistic lock)
   ├─ Check if redeemable (count < limit)
   ├─ If yes → increment count, set status = "success"
   └─ If no → set status = "failed"
   ↓
4. Client can poll/subscribe for status updates
```

### Key Design Decisions

#### 1. Idempotency via Unique Key
- Client provides `idempotency_key` in every request
- Database unique index on `idempotency_key` prevents duplicates
- Retry-safe: same request twice returns 409 on second attempt

#### 2. Async Job Processing
- Creates fast, non-blocking API responses
- Sidekiq handles heavy lifting (database updates)
- Clients get immediate feedback ("queued") and can check status later

#### 3. Pessimistic Locking
- `coupon.lock!` in transaction prevents race conditions
- Ensures accurate redemption counts under concurrent requests
- Example: Two simultaneous requests, coupon limit = 1
  - First locks coupon, increments (success)
  - Second waits, then increments fails (limit reached)

#### 4. Status Tracking
- Three states: pending (initial), success (redeemed), failed (limit reached)
- Allows clients to monitor progress and retry logic
- Failed redemptions can be manually reviewed or retried

## Configuration

### Sidekiq

Default configuration uses in-process mode for development. For production, create `config/sidekiq.yml`:

```yaml
---
:concurrency: 5
:timeout: 30
:verbose: false
:queues:
  - default
:max_retries: 3
```

### Environment Variables

```bash
# Database
DATABASE_URL=postgresql://user:password@localhost:5432/coupon_service

# Redis for Sidekiq
REDIS_URL=redis://127.0.0.1:6379/0

# Logging
RAILS_LOG_TO_STDOUT=true
LOG_LEVEL=info
```

## Testing

### Run Test Suite

```bash
# Run all tests
rails test

# Run specific test file
rails test test/models/coupon_test.rb

# Run with verbose output
rails test --verbose
```

### Manual Testing Scenarios

**1. Idempotency**:
```bash
# Request 1 - succeeds
curl -X POST http://localhost:3000/api/redeem \
  -d '{"user_id": 1, "coupon_id": 1, "idempotency_key": "test-1"}'

# Request 2 (same key) - returns 409
curl -X POST http://localhost:3000/api/redeem \
  -d '{"user_id": 1, "coupon_id": 1, "idempotency_key": "test-1"}'
```

**2. Concurrency** (spawn 101 concurrent requests for coupon with limit=100):
```bash
limit=100
for i in {1..101}; do
  curl -X POST http://localhost:3000/api/redeem \
    -d "{\"user_id\": 1, \"coupon_id\": 1, \"idempotency_key\": \"key-$i\"}" &
done
wait
# Check coupon: redeemed_count should be exactly 100 (not 101)
```

**3. Retry Logic**:
- Stop Sidekiq after request is queued
- Check database: status = "pending"
- Restart Sidekiq: job retries and completes
- Status changes to "success" or "failed"

## Monitoring & Debugging

### Sidekiq Web UI
Visit http://localhost:3000/sidekiq to monitor:
- Job queues and statuses
- Failed jobs (with error details)
- Retry schedules
- Performance metrics

### Logs

Development logs: `log/development.log`

```bash
# View real-time logs
tail -f log/development.log

# Find redemption-related logs
grep "redemption" log/development.log
```

### Database Queries

```bash
# List recent redemptions in development console
rails console
> CouponRedemption.order(created_at: :desc).limit(10)
> Coupon.find(1).coupon_redemptions.where(status: 'failed')
```

## Deployment

### Docker

```bash
# Build image
docker build -t coupon-service:latest .

# Run with Docker Compose (includes PostgreSQL & Redis)
docker-compose up

# Or manually
docker run -e DATABASE_URL=postgresql://... \
           -e REDIS_URL=redis://... \
           -p 3000:3000 \
           coupon-service:latest
```

### Kubernetes

Pre-configured Kamal deployment (see `config/deploy.yml`):
```bash
# Deploy
kamal deploy

# Monitor
kamal logs
```

## Project Structure

```
├── app/
│   ├── controllers/api/redemptions_controller.rb  ← API endpoint
│   ├── jobs/redemption_job.rb                     ← Async processing
│   ├── models/
│   │   ├── user.rb
│   │   ├── coupon.rb
│   │   └── coupon_redemption.rb
│   └── ...
├── db/
│   ├── migrate/
│   │   ├── *_create_users.rb
│   │   ├── *_create_coupons.rb
│   │   └── *_create_coupon_redemptions.rb (with indexes)
│   └── seeds.rb                                   ← Sample data
├── config/
│   ├── routes.rb                                  ← Mount Sidekiq Web
│   ├── application.rb                             ← Sidekiq config
│   └── database.yml
└── Gemfile
```

## Troubleshooting

### Jobs Not Processing
```bash
# Check Redis connection
redis-cli ping
# Expected: PONG

# Verify Sidekiq is running
ps aux | grep sidekiq

# Check Sidekiq logs
bundle exec sidekiq -v
```

### Database Locked / Deadlock
- Ensure `coupon.lock!` is inside transaction
- Don't lock for longer than necessary
- Verify unique indexes exist on `idempotency_key` and `[user_id, coupon_id]`

### Duplicate Request Not Detected
- Verify unique index on `coupon_redemptions.idempotency_key`
- Check no NULL values in idempotency_key (NOT NULL constraint)
- Inspect database: `SELECT * FROM coupon_redemptions WHERE idempotency_key = 'key-name';`

### High Latency / Timeouts
- Monitor Sidekiq queue depth (Web UI: `/sidekiq`)
- Increase Sidekiq concurrency: `bundle exec sidekiq -c 10`
- Check PostgreSQL connection pool: `RAILS_MAX_THREADS` ENV var

## Development Tips

### Create Sample Data
```bash
rails db:seed
# Creates 5 users, 3 coupons with limits 10, 50, 100
```

### Console
```bash
rails console

# Check if coupon is redeemable
coupon = Coupon.find(1)
coupon.redeemable?

# See all redemptions for a coupon
coupon.coupon_redemptions.group_by(&:status).map { |k, v| [k, v.count] }
```

### Debugging Jobs
```ruby
# In redemption_job.rb, add:
def perform(redemption_id)
  debugger  # execution pauses here
  # ...
end
```

Then run: `bundle exec sidekiq` and enter debugger.

## Contributing

1. Fork and branch from `main`
2. Run tests: `rails test`
3. Check code quality: `bundle exec rubocop`
4. Submit PR with clear description

## License

MIT
