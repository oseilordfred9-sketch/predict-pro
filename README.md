# Predict Pro

A customer-facing prediction-content platform with Supabase authentication and database services, admin-managed content, five-minute prediction access windows, and Paystack checkout.

## Customer experience
- Email registration and sign-in.
- GH₵100 for 1 prediction credit, GH₵300 for 4 credits, and GH₵500 for 7 credits.
- Mines, Instant Virtuals, and Flip the Coin categories.
- Five-minute access window after a prediction is unlocked.
- Optional SportyBet account reference. This is only a note supplied by the customer; the site does not connect to or verify SportyBet accounts.

## Before deployment
This is a website project, not an already-launched service. Complete the setup and test it before accepting customers or payments.

1. In `public/config.js`, set your Supabase project URL and publishable key.
2. The database SQL was supplied separately during setup. For a fresh Supabase project, use the matching database schema and review all RLS policies before launch. Do not rerun the setup SQL on an existing populated project without checking it first.
3. Create a private Git repository or deploy the project folder through Netlify.
4. Configure these Netlify environment variables (never place secrets in public files):
   - `SUPABASE_URL`
   - `SUPABASE_SERVICE_ROLE_KEY`
   - `PAYSTACK_SECRET_KEY` (start with a test key)
   - `SITE_URL`
5. Deploy with the included `netlify.toml` configuration.
6. In Paystack, configure the webhook URL as `https://YOUR-SITE/.netlify/functions/paystack-webhook` and subscribe to `charge.success`.
7. Register your owner account, then promote that account to admin using the SQL command below.

## Make your account an administrator
After registering your owner account on the deployed website, run this in Supabase SQL Editor, replacing the email address:

```sql
update public.profiles p
set role = 'admin'
from auth.users u
where p.id = u.id
  and lower(u.email) = lower('YOUR-OWNER-EMAIL');
```

Sign out and sign in again to load the admin dashboard.

## Test before launch
- Use Paystack test credentials first.
- Test successful, failed, abandoned, and duplicate webhook events.
- Confirm credits are added only after server-side payment verification.
- Confirm customers cannot access unpublished predictions or other customers' records.
- Confirm prediction unlocks deduct exactly one credit and expire after five minutes.
- Switch to live payment credentials only after merchant approval and successful testing.

## Security and customer information
- The Supabase publishable key belongs in `public/config.js`; it is designed for browser use when Row Level Security and policies are correctly configured.
- Keep `SUPABASE_SERVICE_ROLE_KEY` and `PAYSTACK_SECRET_KEY` only in Netlify's private environment variables.
- Never request or store a customer's SportyBet password.
- Prediction selections are not guaranteed outcomes. Display age and responsible-use notices where required.
- Confirm Paystack's current merchant eligibility requirements and applicable Ghanaian rules before selling betting-related prediction content.
