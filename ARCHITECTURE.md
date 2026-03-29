# Coupon Redemption Service - Architecture Guide

## System Overview

The Coupon Redemption Service is a production-grade Rails 8.1 microservice designed to process coupon redemptions asynchronously while maintaining data integrity and preventing duplicate requests.

```
┌─────────────────────────────────────────────────────────────────────┐
│                        CLIENT APPLICATION                            │
│                    (Mobile App / Web Frontend)                       │
└────────────────────────┬────────────────────────────────────────────┘
                         │
                         │ POST /api/redeem
                         │ {user_id, coupon_id, idempotency_key}
                         ↓
┌─────────────────────────────────────────────────────────────────────┐
│                      RAILS WEB SERVER (Puma)                         │
│                    Port 3000, 5 processes                            │
│                                                                       │
│  ┌─────────────────────────────────────────────────────────────┐    │
│  │ POST /api/redeem (API::RedemptionsController#create)         │    │
│  ├──────────────────────────────────────────────────────────────┤    │
│  │ 1. Validate params (user_id, coupon_id, idempotency_key)    │    │
│  │ 2. Create CouponRedemption record with status: "pending"    │    │
│  │    └─ Unique index on idempotency_key prevents duplicates   │    │
│  │ 3. Enqueue RedemptionJob to Sidekiq queue                   │    │
│  │ 4. Return 202 Accepted (with retry on 409 Conflict)         │    │
│  └──────────────────────────────────────────────────────────────┘    │
│                         │                                            │
│                         ↓ (async)                                    │
│             Sidekiq Job Queue (Redis)                               │
└──────────────────────────┬──────────────────────────────────────────┘
                           │
                           ↓
┌─────────────────────────────────────────────────────────────────────┐
│              SIDEKIQ WORKER PROCESS (Background Job)                │
│                  RedemptionJob#perform(redemption_id)               │
│                                                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ 1. Fetch CouponRedemption and Coupon from database          │   │
│  │ 2. BEGIN TRANSACTION                                         │   │
│  │ 3. coupon.lock!  (Pessimistic lock - wait for exclusive)    │   │
│  │ 4. IF redeemed_count < limit:                               │   │
│  │      coupon.increment!(:redeemed_count)  [atomic]           │   │
│  │      set redemption.status = "success"                      │   │
│  │    ELSE:                                                     │   │
│  │      set redemption.status = "failed"                       │   │
│  │ 5. COMMIT TRANSACTION                                        │   │
│  │ 6. Return (job completed)                                    │   │
│  │                                                              │   │
│  │ Error Handling:                                              │   │
│  │  - StandardError → retry_on with exponential backoff        │   │
│  │    (attempts: 5s, 10s, 15s max)                             │   │
│  │  - RecordNotFound → discard_job (skip retries)              │   │
│  └──────────────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────┘
                           │
                           ↓
┌─────────────────────────────────────────────────────────────────────┐
│                    PostgreSQL DATABASE                              │
│                                                                      │
│  ┌──────────────────────────────────────────────────────────────┐   │
│  │ users (id, email, created_at, updated_at)                    │   │
│  ├──────────────────────────────────────────────────────────────┤   │
│  │ coupons (id, code, limit, redeemed_count, ...)               │   │
│  ├──────────────────────────────────────────────────────────────┤   │
│  │ coupon_redemptions (id, user_id, coupon_id, status, ...)     │   │
│  │ Indexes:                                                     │   │
│  │  - UNIQUE on idempotency_key                                │   │
│  │  - UNIQUE on [user_id, coupon_id]                           │   │
│  │  - Foreign keys: user_id, coupon_id                         │   │
│  └──────────────────────────────────────────────────────────────┘   │
└──────────────────────────┬──────────────────────────────────────────┘
                           │
┌──────────────────────────┴──────────────────────────────────────────┐
│                      INFRASTRUCTURE                                 │
├──────────────────────────────────────────────────────────────────────┤
│ Redis (localhost:6379) - Sidekiq queue storage & caching            │
│ PostgreSQL (localhost:5432) - Primary data store                    │
│ Sidekiq Web UI (/sidekiq) - Job monitoring & management             │
└──────────────────────────────────────────────────────────────────────┘
```

## Data Model

### User
```ruby
class User < ApplicationRecord
  validates :email, presence: true, uniqueness: true
  has_many :coupon_redemptions, dependent: :destroy
  has_many :coupons, through: :coupon_redemptions
end
```
- **Purpose**: Represents end users who redeem coupons
- **Constraint**: Email must be unique
- **Relationships**: Can have multiple redemptions, can redeem multiple coupons

### Coupon
```ruby
class Coupon < ApplicationRecord
  validates :code, presence: true, uniqueness: true
  validates :limit, numericality: { greater_than: 0 }
  has_many :coupon_redemptions, dependent: :destroy
  
  def redeemable?
    redeemed_count < limit
  end
end
```
- **Purpose**: Represents promotional coupons with redemption limits
- **Key Attributes**:
  - `code`: Unique coupon code (e.g., "SUMMER2024")
  - `limit`: Maximum number of times it can be redeemed
  - `redeemed_count`: Current number of successful redemptions
- **Logic**: `redeemable?` checks if more redemptions are possible

### CouponRedemption (Join Model)
```ruby
class CouponRedemption < ApplicationRecord
  belongs_to :user
  belongs_to :coupon
  validates :idempotency_key, presence: true, uniqueness: true
  validates :status, inclusion: { in: %w[pending success failed] }
end
```
- **Purpose**: Records each redemption attempt
- **Key Attributes**:
  - `idempotency_key`: Unique request identifier (prevents duplicates)
  - `status`: Current state of redemption (pending → success/failed)
- **Unique Indexes**:
  - `idempotency_key`: Prevents duplicate requests from being processed twice
  - `[user_id, coupon_id]`: Prevents same user from redeeming same coupon twice

## Request Flow (Sequence Diagram)

```
Client                Rails API              Sidekiq Worker          Database
  │                      │                        │                      │
  │─POST /api/redeem────→│                        │                      │
  │                      │                        │                      │
  │                      │──Validate params───────────→────→        SELECT
  │                      │                        │      ├─ User exists?
  │                      │                        │      └─ Coupon exists?
  │                      │                        │                      │
  │                      │──CREATE CouponRedemption────→                │
  │                      │                        │  ├─ status='pending'│
  │                      │                        │  ├─ idempotency_key │
  │                      │                        │  └─ UNIQUE constraint
  │                      │                        │                      │
  │◄─202 Accepted────────│◄──Quick response──────│                      │
  │  redemption_id:42    │                        │                      │
  │                      │                        │                      │
  │                      │──Enqueue job───────→ Sidekiq Worker          │
  │                      │                        │                      │
  │                      │  (network latency     │                      │
  │                      │   2-5 seconds)         │    BEGIN TRANSACTION│
  │                      │                        │    │                │
  │                      │                        │──SELECT coupon FOR UPDATE
  │                      │                        │    │                │
  │                      │                        │────→ coupon.lock!   │
  │                      │                        │    │ redeemed=95    │
  │                      │                        │    │ limit=100      │
  │                      │                        │                      │
  │                      │                        │─IF redeemable? ─ YES│
  │                      │                        │    │  UPDATE coupon │
  │                      │                        │    │  redeemed=96   │
  │                      │                        │    │  COMMIT        │
  │                      │                        │                      │
  │                      │                        │──UPDATE redemption  │
  │                      │                        │   status='success'  │
  │                      │                        │                      │
```

## Concurrency & Safety

### Problem: Race Condition
```
Two simultaneous requests, coupon limit = 1:

Request 1               Request 2
   │                       │
   ├─ Read count (0)       ├─ Read count (0)
   │  Is 0 < 1? YES        │  Is 0 < 1? YES
   │  Increment (1)        │  Increment (1)  ← WRONG! Should fail
   │  ✓ Success            │  ✗ Failed
   │
   Result: count = 1 (OR 2 if no locking)
```

### Solution: Pessimistic Locking
```
Request 1               Request 2
   │                       │
   ├─ LOCK coupon          ├─ LOCK coupon (waiting...)
   │  Read count (0)       │
   │  Is 0 < 1? YES        │
   │  Increment (1)        │
   │  COMMIT               │
   │  ✓ Success            │
   │  Release lock         │
                           ├─ LOCK acquired
                           │  Read count (1)
                           │  Is 1 < 1? NO
                           │  ✗ Failed
   │                       │  COMMIT
   │                       │  Release lock
   │                       │
   Result: count = 1 (CORRECT!)
```

### Implementation
```ruby
Coupon.transaction do
  coupon.lock!  # Exclusive row lock, waits for other transactions
  
  if coupon.redeemable?
    coupon.increment!(:redeemed_count)  # Atomic operation
    redemption.update!(status: "success")
  else
    redemption.update!(status: "failed")
  end
  # Transaction commits, lock releases
end
```

## Idempotency & Duplicate Prevention

### Problem: Duplicate Processing
```
Client might retry same request:
- Network timeout → automatic retry
- User clicks button twice
- Browser back button + submit

Result: Coupon redeemed twice with one request
```

### Solution: Idempotency Key
```
1. Client generates unique ID:
   idempotency_key: "order-12345-v1"
   idempotency_key: "request-uuid-a1b2c3d4"

2. Database unique constraint:
   CREATE UNIQUE INDEX ON coupon_redemptions(idempotency_key)

3. First request:
   ├─ INSERT with idempotency_key → Success (id #1)
   └─ Return: 202 Accepted

4. Duplicate request (same key):
   ├─ INSERT with idempotency_key → UNIQUE violation
   └─ Catch & Return: 409 Conflict

5. Client knows: Don't retry, request already processed
```

## Error Handling & Retries

### Job Failure Scenarios

#### Transient Failures (Retryable)
```ruby
# These trigger automatic retries with backoff
ActiveRecord::Deadlocked      # Database lock timeout
Timeout::Error                # Network timeout
StandardError                 # Generic error
```

**Retry Strategy**:
```ruby
retry_on StandardError, wait: 5.seconds, attempts: 3
```
- 1st attempt fails → Wait 5 seconds → retry
- 2nd fail → Wait 5 seconds → retry
- 3rd fail → Discard job, move to dead-letter queue
- Visible in Sidekiq Web UI under "Failed" tab

#### Permanent Failures (Non-retryable)
```ruby
# These are discarded immediately
ActiveRecord::RecordNotFound  # Redemption/coupon deleted
ActiveJob::DeserializationError  # Invalid job data
```

## API Response Codes

| Code | Scenario | Example |
|------|----------|---------|
| 202 | Job accepted for processing | Valid new request |
| 400 | Missing/invalid parameters | Missing user_id |
| 409 | Duplicate idempotency_key | Retry of same request |
| 422 | Invalid data (wrong type) | coupon_id: "abc" |
| 500 | Server/database error | Unexpected exception |

## Monitoring & Observability

### Sidekiq Web UI (`/sidekiq`)
- **Queued Jobs**: Pending jobs waiting to be processed
- **Working Jobs**: Currently processing (shows duration)
- **Failed Jobs**: Failed with retry attempts exhausted
- **Processed**: Total successfully completed
- **Redis Connection**: Confirms Sidekiq ↔ Redis connection

### Application Logs (`log/development.log`)
```log
INFO: Processing redemption ID=42
INFO: Redemption succeeded: ID=42, New count=51
WARN: Redemption failed - limit reached: ID=43, Limit=50
ERROR: Redemption job error: ID=42, Error=connection timeout
```

### Database Queries
```ruby
# Check status distribution
CouponRedemption.group(:status).count
# => {"success"=>450, "failed"=>12, "pending"=>0}

# Find failed redemptions (need investigation)
CouponRedemption.failed.recent(10)

# Coupon performance
Coupon.each { |c| puts "#{c.code}: #{c.redeemed_count}/#{c.limit}" }
```

## Performance Characteristics

### Latency Profile
```
POST /api/redeem request
├─ Validation: 1-2ms
├─ Database INSERT: 5-10ms
├─ Job enqueue: 2-5ms
└─ Response: 8-17ms total (202 Accepted)

Total time to client: ~15ms (sub-20ms guarantee)

Background job processing (by Sidekiq):
├─ Fetch from queue: 1-2ms
├─ Database SELECT coupon: 3-8ms
├─ Transaction + lock + update: 10-20ms
├─ Update status: 5-10ms
└─ Job complete: 20-40ms total
```

### Throughput
```
Single Rails process (Puma):
- ~100 API requests/second
- Depends on database pool size and disk I/O

Sidekiq worker:
- Default concurrency: 5 threads
- ~50-200 jobs/second (depends on transaction times)
- Concurrency: -c 10 doubles to ~100-400 jobs/second

Network effect:
- If 100 req/s arrives → queues in Sidekiq
- Workers process at ~50-200/s
- Queue depth grows until network slows → equilibrium
```

## Scaling Strategies

### Horizontal Scaling (Multiple Servers)
```
┌─────────────┐     ┌─────────────┐
│ Rails-1     │     │ Rails-2     │
│ Puma:3000   │────→│ Puma:3000   │
└─────────────┘     └─────────────┘
       │                    │
       └────────┬───────────┘
                ↓
        Load Balancer
        (nginx/HAProxy)
                ↑
                │
        PostgreSQL (1 primary)
                ↑
                │
        Redis (1 instance shared)
                ↑
                │
        Sidekiq-1  Sidekiq-2  Sidekiq-N
```

### Database Scaling
- **Current**: Single PostgreSQL instance
- **Bottleneck**: coupon table (frequent writes, locks)
- **Solution**: Connection pooling + read replicas for reads

```yaml
# config/database.yml
production:
  primary: &primary
    adapter: postgresql
    username: postgres
    pool: 20  # Increase from default 5
    
  replica:
    <<: *primary
    replica: true
    host: replica.example.com
```

### Redis Scaling
- **Current**: Single Redis instance
- **Risk**: Single point of failure for job queue
- **Solution**: Redis Sentinel or Cluster for HA
  
```ruby
# config/sidekiq.yml
redis:
  url: redis-sentinel://sentinel1:26379,sentinel2:26379,sentinel3:26379/0
  sentinels:
    - { host: sentinel1, port: 26379 }
    - { host: sentinel2, port: 26379 }
    - { host: sentinel3, port: 26379 }
```

## Testing Strategy

### Unit Tests
```ruby
# test/models/coupon_test.rb
test_coupon_redeemable_when_under_limit
test_coupon_not_redeemable_when_limit_reached
test_coupon_validates_code_uniqueness
test_coupon_validates_limit_positive
```

### Integration Tests
```ruby
# test/integration/redemption_flow_test.rb
test_successful_redemption_creates_job
test_duplicate_request_returns_409
test_concurrent_purchases_respect_limit
test_job_retries_on_error
test_job_logs_correctly
```

### API Tests
```ruby
# test/controllers/api/redemptions_controller_test.rb
test_post_redeem_with_valid_params
test_post_redeem_with_missing_params
test_post_redeem_returns_202
test_post_redeem_returns_409_on_duplicate
```

### Load Tests
```bash
# Apache Bench
ab -n 1000 -c 100 http://localhost:3000/api/redeem

# wrk (Lua-based)
wrk -t4 -c100 -d30s http://localhost:3000/api/redeem
```

## Deployment Architecture

### Production Environment
```
Git Repository
     ↓
CI/CD Pipeline (GitHub Actions)
├─ Run tests
├─ Code quality checks
├─ Build Docker image
└─ Push to registry
     ↓
Kubernetes Cluster
├─ Service: Rails (3 replicas)
├─ Service: Sidekiq (2 workers)
├─ Service: PostgreSQL (1 primary + repl)
└─ Service: Redis (1 + sentinel)
```

### Docker Deployment
```dockerfile
FROM ruby:3.2.2
RUN apt-get install -y postgresql-client
COPY Gemfile Gemfile.lock ./
RUN bundle install
COPY . .
RUN rails assets:precompile
EXPOSE 3000
CMD ["rails", "server", "-b", "0.0.0.0"]
```

### Environment Variables (Production)
```bash
DATABASE_URL=postgresql://user:pass@db.prod.internal:5432/coupon_service
REDIS_URL=redis://redis.prod.internal:6379/0
RAILS_ENV=production
SECRET_KEY_BASE=<generated secret>
```

## Future Enhancements

1. **API Authentication**: Add JWT or OAuth2
2. **Rate Limiting**: Implement per-user rate limits
3. **Metrics**: Prometheus metrics for job duration/throughput
4. **Caching**: Cache coupon limits in Redis (with invalidation)
5. **Bulk Operations**: Support multiple redemptions in one request
6. **Webhooks**: Notify client when redemption completes
7. **Audit Log**: Track all state changes for compliance
8. **Rollback**: Ability to reverse a redemption

---

**Architecture Revision**: 1.0 (March 29, 2026)  
**Last Updated**: Rails 8.1, Ruby 3.2.2, Sidekiq 7.x
