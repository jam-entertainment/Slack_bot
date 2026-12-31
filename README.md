# Billing Slack Bot

Unsubscribes billing platform customers from Slack. In the QA chat channel, choose **⋮ → Deactivate user** on a
request, fill in the form, and the bot replies in the thread with the result.

It has no database and no billing logic. It calls each platform's support endpoints. Supported platforms:

| Platform | What the bot does | Reply |
|---|---|---|
| **Jam LK** (Mobitel) | Unsubscribes. Not mSpace, which has to be done in the admin | Packages and Mobitel's answer, and a warning if the customer is still active through mSpace |
| **Tamaituk Jam, Citron, Punch, Troika** (Safaricom) | Unsubscribes if still active, then blacklists from every app | Dates, total billed and blacklist, one reply per app |
| **Lil'm Kenya** (Safaricom, Equitel) | Unsubscribes if still active or new, then blacklists from every app | The same, with the app's name instead of a short code |

## How it works

1. Slack sends the shortcut click to `POST /slack/interactions`. The bot checks Slack's signature and opens an empty
   form. Nothing is read from the message, as requests can be images.
2. When a platform is chosen, Slack tells the bot, which updates the form with that platform's services. Tamaituk's
   come from `config/platforms.yml`, the others from the platform (`GET /v1/support/apps`, remembered for 5 minutes).
3. Slack sends the submitted form to the same URL. The bot checks the fields, closes the form and queues
   `UnsubscribeJob`.
4. The job calls `POST /v1/support/unsubscribe` once for each app of the chosen service. The platform runs its normal
   unsubscribe and answers with the outcome.
5. The job replies in the request's thread, once for each app.

| Path | What it does |
|---|---|
| `config/platforms.yml` | Platforms shown in the form, and Tamaituk's short codes and apps |
| `app/controllers/slack/interactions_controller.rb` | Receives everything from Slack |
| `app/services/slack/unsubscribe_form.rb` | The form and its checks |
| `app/services/billing_platform/client.rb` | Calls the billing platform |
| `app/services/billing_platform/app_list.rb` | Remembers each platform's apps |
| `app/jobs/unsubscribe_job.rb` | Runs the unsubscribe and writes the reply |

## Settings

Put these in `.env` (never committed):

| Variable | Value |
|---|---|
| `SLACK_BOT_TOKEN` | Bot User OAuth Token (`xoxb-…`) |
| `SLACK_SIGNING_SECRET` | From the Slack app's Basic Information page |
| `SLACK_QA_CHANNEL_ID` | The only channel the bot works in (`C…`) |
| `LK_URL` | Jam LK address, e.g. `http://localhost:4000` |
| `LK_EMAIL`, `LK_PASSWORD` | The bot's admin user on Jam LK, see below |
| `TAMAITUK_JAM_URL`, `_EMAIL`, `_PASSWORD` | The same for Tamaituk Jam. Also for `TAMAITUK_CITRON`, `TAMAITUK_PUNCH`, `TAMAITUK_TROIKA` and `LILM_KENYA` |
| `REDIS_URL` | Optional, default `redis://localhost:6379/5` |
| `SECRET_KEY_BASE` | Production only, from `bin/rails secret` |

## The bot's user on the billing platform

In the platform's admin, open **Configuration → Admin Users** and create a user for the bot:

- **Role**: `Network`, and **Network**: `Mobitel` on LK, `Safaricom` on Tamaituk. This role can only view and
  unsubscribe that network's customers. Tamaituk's support endpoint also blacklists for it.
- On **Lil'm Kenya** use the role `Member` instead, as a `Network` user only has one of its two networks.
- **Password**: long and unique. Changing it stops the bot until its settings are updated.

The same login works for every app on that platform, and also opens the admin website. Keep it only on the bot's
server and always use an `https://` URL outside local development.

## Slack app

- **Interactivity & Shortcuts**: turn on, Request URL `https://<host>/slack/interactions`
- **Shortcut**: type *On messages*, Callback ID `deactivate_user`
- **Bot token scopes**: `commands`, `chat:write`
- Invite the bot to the channel: `/invite @<bot name>`

## Run locally

```bash
bundle install
bin/rails server -p 3001
bundle exec sidekiq          # second terminal
ngrok http 3001              # third terminal
```

Restart both the server and Sidekiq after changing `.env` or `config/platforms.yml`.

## Test

```bash
bin/rails test
```

## New apps

- **LK**: new apps appear in the form by themselves, within 5 minutes, once they have a Mobitel package.
- **Lil'm Kenya**: the same, once they have any package.
- **Tamaituk**: add the short code, app code and name to `config/platforms.yml`, then restart the bot. The app code must
  be the same as in the platform's admin.
