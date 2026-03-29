# Coupon Redemption Service - Complete Setup Guide

This guide provides step-by-step instructions to get the Coupon Redemption Service running on your local machine.

## Prerequisites

### System Requirements
- Ruby 3.1 or higher (verified with 3.2.2)
- PostgreSQL 9.3 or higher
- Redis 6.0 or higher
- Git

### Check Your Environment

```bash
ruby --version      # Should be >= 3.1.0
psql --version      # Should show PostgreSQL version
redis-cli --version # Should show Redis version
```

## Step 1: PostgreSQL Setup

### macOS (Homebrew)
```bash
brew install postgresql@15
brew services start postgresql@15

# Create superuser password if needed
psql -U postgres -c "ALTER USER postgres WITH PASSWORD 'postgres';"
```

### Linux (Ubuntu/Debian)
```bash
sudo apt-get install postgresql postgresql-contrib
sudo systemctl start postgresql
sudo systemctl enable postgresql

# Create superuser password if needed
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD 'postgres';"
```

### Windows (PostgreSQL Installer)
- Download from https://www.postgresql.org/download/windows/
- Run installer, remember the superuser password
- Verify in PowerShell: `psql -U postgres -c "SELECT version();"`

### Verify PostgreSQL
```bash
psql -U postgres -c "SELECT version();"
# Should display PostgreSQL version info
```

## Step 2: Redis Setup

### macOS (Homebrew)
```bash
brew install redis
brew services start redis
redis-cli ping  # Should respond with PONG
```

### Linux (Ubuntu/Debian)
```bash
sudo apt-get install redis-server
sudo systemctl start redis-server
redis-cli ping  # Should respond with PONG
```

### Windows (WSL2 recommended)
```bash
# Install in WSL2 Ubuntu
wsl
sudo apt-get install redis-server
redis-server &
redis-cli ping
```

## Step 3: Clone and Setup Rails Application

```bash
# Clone repository
git clone <your-repo-url>
cd coupon_redemption_service

# Install Ruby dependencies
bundle install

# Create .env file for database credentials (if needed)
cat > .env << EOF
# Database
DATABASE_URL=postgresql://postgres:postgres@localhost:5432/coupon_redemption_service_development
REDIS_URL=redis://localhost:6379/0
EOF

# Setup database
rails db:create          # Create databases
rails db:migrate         # Run migrations  
rails db:seed           # Populate with sample data
```

### If You Get "no database exists"

```bash
# Verify PostgreSQL is running
psql -U postgres -c "SELECT version();"

# Try with explicit connection details
PGUSER=postgres PGPASSWORD=postgres rails db:create
PGUSER=postgres PGPASSWORD=postgres rails db:migrate
PGUSER=postgres PGPASSWORD=postgres rails db:seed
```

### If You Get "password not supplied"

Option A: Set password in environment
```bash
export PGPASSWORD=postgres
rails db:create db:migrate db:seed
```

Option B: Modify config/database.yml
```yaml
development:
  <<: *default
  database: coupon_redemption_service_development
  username: postgres
  password: postgres  # Use your PostgreSQL password
```

Option C: Use peer authentication (Linux only)
```bash
# Change database.yml to remove host and use peer auth
# development:
#   <<: *default
#   database: coupon_redemption_service_development
# Then: sudo -u postgres rails db:create db:migrate db:seed
```

## Step 4: Run the Application

### Terminal 1: Start Redis (if not running as service)
```bash
redis-server
# Should show: Ready to accept connections
```

### Terminal 2: Start Sidekiq Worker
```bash
cd coupon_redemption_service
bundle exec sidekiq
# Should show: Sidekiq 7.3.x starting...
```

### Terminal 3: Start Rails Server
```bash
cd coupon_redemption_service
rails server -b 0.0.0.0 -p 3000
# Should show: Listening on http://0.0.0.0:3000
```

## Step 5: Verify Everything Works

### Check Rails Server
```bash
curl http://localhost:3000/up
# Should respond with: {"status":"ok"}
```

### Check Sidekiq Web UI
Open browser: http://localhost:3000/sidekiq
- Should show Sidekiq dashboard
- "Connected" status for Redis

### Test the API
```bash
curl -X POST http://localhost:3000/api/redeem \
  -H "Content-Type: application/json" \
  -d '{
    "user_id": 1,
    "coupon_id": 1,
    "idempotency_key": "test-key-1"
  }'

# Should respond with:
# {"status":"queued","redemption_id":1}
```

### Check Job Processing
1. Visit http://localhost:3000/sidekiq
2. Look for completed jobs
3. Query database:
   ```bash
   rails console
   > CouponRedemption.last
   > # Should see status: "success" or "failed"
   ```

## Troubleshooting

### Database Issues

**Error: "role 'gs' does not exist"**
```bash
# Solution: Use postgres user explicitly
PGUSER=postgres PGPASSWORD=postgres rails db:create
```

**Error: "Ident authentication failed"**
```bash
# Solution: Edit /etc/postgresql/14/main/pg_hba.conf (Linux)
# Change "ident" to "md5" or "trust" for local connections
# Then restart: sudo systemctl restart postgresql
```

**Error: "connect ENOENT /tmp/.s.PGSQL.5432"**
```bash
# Solution: PostgreSQL socket is missing, restart PostgreSQL
sudo systemctl restart postgresql  # Linux
brew services restart postgresql   # macOS
```

### Redis Issues

**Error: "connection refused"**
```bash
# Check Redis is running
redis-cli ping
# If not: redis-server (background mode: redis-server &)
```

### Sidekiq Issues

**Error: "No route to host for Redis"**
```bash
# Verify Redis is listening on localhost:6379
redis-cli -h localhost ping  # Should respond PONG
```

**Jobs not processing**
```bash
# Check Sidekiq is running and connected
# Verify in /sidekiq dashboard
# Check logs: tail -f log/development.log
```

### Rails Server Issues

**Error: "Address already in use"**
```bash
# Find process using port 3000
lsof -i :3000
# Kill it: kill -9 <PID>
# Or use different port: rails server -p 3001
```

## Common Setup Scenarios

### Setup for Development (All Services Local)

```bash
# Terminal 1
redis-server

# Terminal 2
cd coupon_redemption_service
bundle exec sidekiq --verbose

# Terminal 3
cd coupon_redemption_service
rails server

# Terminal 4 (for testing)
cd coupon_redemption_service
rails console
```

### Setup with Docker Compose

Create `docker-compose.yml`:
```yaml
version: '3.8'
services:
  postgres:
    image: postgres:15-alpine
    environment:
      POSTGRES_PASSWORD: postgres
    ports:
      - "5432:5432"
    volumes:
      - postgres_data:/var/lib/postgresql/data

  redis:
    image: redis:7-alpine
    ports:
      - "6379:6379"

  app:
    build: .
    ports:
      - "3000:3000"
    depends_on:
      - postgres
      - redis
    environment:
      DATABASE_URL: postgresql://postgres:postgres@postgres:5432/coupon_redemption_service_development
      REDIS_URL: redis://redis:6379/0

volumes:
  postgres_data:
```

Then: `docker-compose up`

### Setup for Testing

```bash
# Run test suite
rails test

# Run specific test
rails test test/integration/api_test.rb

# Run with verbose output
rails test --verbose

# Run with coverage
COVERAGE=true rails test
```

## Next Steps

1. Read [README.md](README.md) for API documentation
2. Check [.github/copilot-instructions.md](.github/copilot-instructions.md) for architecture
3. Review `.ruby-version` (3.2.2) and `Gemfile` for dependencies
4. Start making API requests to `/api/redeem` endpoint

## Getting Help

### View Logs
```bash
# Rails logs
tail -f log/development.log

# Sidekiq logs  
tail -f log/sidekiq.log  # Or check Sidekiq web UI

# Database queries (in Rails console)
ActiveRecord::Base.logger = Logger.new(STDOUT)
Coupon.find(1)
```

### Database Inspection
```bash
rails console
Coupon.all
User.all
CouponRedemption.all

# Check specific redemption
CouponRedemption.find_by(idempotency_key: 'your-key')

# See job statuses
CouponRedemption.group(:status).count
```

### Check Service Status
```bash
# PostgreSQL
psql -U postgres -c "SELECT version();"

# Redis
redis-cli info server

# Sidekiq
curl http://localhost:3000/sidekiq (in browser)
```

## Quick Reference Commands

```bash
# Database
rails db:create          # Create databases
rails db:migrate         # Run migrations
rails db:seed           # Load sample data
rails db:reset          # Drop, create, and seed

# Server
rails server                # Start Rails on :3000
bundle exec sidekiq         # Start Sidekiq worker
redis-server               # Start Redis

# Testing
rails test                  # Run all tests
rails console              # Interactive Ruby console

# Debugging
rails server --debug        # Start with debugger enabled
bundle exec sidekiq -v      # Verbose Sidekiq output
tail -f log/development.log # Watch logs
```

---

**Last Updated**: March 29, 2026  
**Ruby Version**: 3.2.2  
**Rails Version**: 8.1.0  
**PostgreSQL**: 9.3+  
**Redis**: 6.0+
