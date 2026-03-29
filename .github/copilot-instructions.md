# Coupon Redemption Service - AI Agent Instructions

## Project Overview
A production-style Rails 8.1 backend service that processes coupon redemptions asynchronously with Sidekiq. Key challenge: prevent duplicate processing while handling concurrent requests safely.

## Architecture & Data Flow

### Core Components
- **Models**: `User`, `Coupon`, `CouponRedemption` (join model with business logic)
- **API**: `Api::RedemptionsController` handles POST requests to `/api/redeem`
- **Background Jobs**: `RedemptionJob` (Sidekiq) processes redemptions asynchronously  
- **Infrastructure**: PostgreSQL (database), Redis (Sidekiq queue), Puma (web server)

### Critical Patterns

#### 1. Idempotency & Duplicate Prevention
- Unique index on `coupon_redemptions.idempotency_key` prevents duplicate requests
- Client provides `idempotency_key` in request; server uses it as insert key
- Duplicate requests return 409 Conflict via `ActiveRecord::RecordNotUnique` rescue
- See: `db/migrate/20260329062731_create_coupon_redemptions.rb`

#### 2. Concurrency Safety
- `CouponRedemption` has unique index on `[:user_id, :coupon_id]` (one redemption per user per coupon)
- `RedemptionJob` uses `coupon.lock!` (pessimistic locking) to prevent race conditions on increment
- Always increment within `Coupon.transaction` block to ensure atomicity
- Pattern: `coupon.lock!` → check `redeemable?` → increment → update status

#### 3. Status Tracking
- `coupon_redemptions.status`: `pending` (created) → `success` (redeemed) or `failed` (limit reached)
- Allows tracking and manual inspection of failed redemptions

### Key Files & Their Roles
- `config/application.rb`: Sets `active_job.queue_adapter = :sidekiq`
- `config/routes.rb`: Mounts Sidekiq Web UI at `/sidekiq`; API route at POST `/api/redeem`
- `app/models/coupon_redemption.rb`: Add validations here (idempotency_key presence, status enum)
- `app/models/coupon.rb`: Add `redeemable?` method, `has_many :coupon_redemptions`
- `app/jobs/redemption_job.rb`: Use `retry_on StandardError, wait: 5.seconds, attempts: 3`
- `app/controllers/api/redemptions_controller.rb`: Validate params, create record, enqueue job

## Development Workflow

### Setup
```bash
ruby -v  # Requires Ruby 3.1+
bundle install
rails db:create db:migrate
```

### Running Services
- **Rails server** (development): `rails server` → http://localhost:3000
- **Redis**: `redis-server` (background, required for Sidekiq)
- **Sidekiq worker**: `bundle exec sidekiq` → monitors job queue, processes async

### Testing the API
```bash
POST /api/redeem
{
  "user_id": 1,
  "coupon_id": 2,
  "idempotency_key": "unique-request-id"
}
```
- Response: `{"status": "queued"}` (202)
- Duplicate request: `{"error": "Duplicate request"}` (409)
- Monitor job progress at http://localhost:3000/sidekiq

## Conventions & Best Practices

### Adding Features
- **New redemption logic**: Add to `RedemptionJob#perform`, use `coupon.lock!` for updates
- **Validations**: Place in models, not controller; use `validates` macro
- **Error handling**: Catch specific exceptions; retry_on for transient failures
- **Logging**: Use `Rails.logger.info/error` in jobs; Sidekiq auto-captures job lifecycle

### Testing Patterns
- Test idempotency: submit same request twice, verify 409 on second
- Test concurrency: spawn multiple jobs for same coupon, verify counter accuracy
- Test retry logic: simulate failures, verify automatic retries with backoff
- Use Rails test database (separate from development)

### Database Operations
- All critical updates use `Coupon.transaction` + `coupon.lock!`
- Unique indexes prevent application-level validation race conditions
- Migrations must include both table changes and index additions
- Never modify redeemed_count without transaction

## Common Tasks

| Task | Command/File |
|------|------|
| Generate migration | `rails g migration AddXxxToYyy` |
| Create new job | `rails g job JobName` → extends `ApplicationJob` |
| Create new controller | `rails g controller api/resource` |
| View background jobs | http://localhost:3000/sidekiq |
| Seed database | `rails db:seed` (edit `db/seeds.rb`) |
| Run tests | `rails test` or `bin/ci` |
| Check code quality | `bundle exec rubocop` |

## Dependency Insights
- **Sidekiq 7.0+**: Requires Redis; configure via `config/sidekiq.yml` (optional, uses defaults)
- **Solid Queue/Cache/Cable**: Alternative job/cache adapters; currently using Sidekiq
- **Stimulus/Turbo**: Frontend frameworks (unused in API); can remove if API-only
- **Brakeman**: Security scanner; run before deployment

## Troubleshooting
- **Jobs not processing**: Check Redis running (`redis-cli ping` → PONG)
- **Duplicate requests failing**: Verify idempotency_key is unique per request
- **Concurrency errors**: Always use `coupon.lock!` before incrementing; check transaction wrapping
- **Migration fails**: Ensure unique index name doesn't conflict; use timestamps in migration name
