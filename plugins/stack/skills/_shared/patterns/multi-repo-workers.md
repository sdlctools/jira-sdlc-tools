# Pattern: an API with workers, a broker and a scarce resource

An API (often in one member repo) plus **worker processes on the host** (in other members) that
take jobs from a **broker** (Kafka, Redis, RabbitMQ) and use a **scarce resource** (a GPU, a
licensed tool, a rate-limited account). Usually a [workspace of submodules](submodule-workspace.md):
read that page first for the members, the root `./stack` and the checkouts; this page adds what
the workers, the broker and the scarce resource need.

The test from the survey decides each part: *can one copy's changes break another copy that
still runs old code?* Two versions of a worker reading one queue consume each other's jobs, so
the queue is per instance; one GPU can't be split, so it is shared, one job at a time.

## What an instance gets

| Part | Shared or own copy | Why | How |
| -- | -- | -- | -- |
| the API | own copy | its code is the branch's | a port from the instance's block |
| the database | own copy | a branch's migration must not reach the main data | its own container or database, empty + migrated (or a copy the human chose, its queued jobs cleared) |
| the workers | own copy | their code is the branch's | started by `start` from the instance's checkout, each by PID file in its own process group |
| the broker | shared | one broker is enough, and a second costs memory and ports | the main checkout's, checked by `start` (its port in `SHARED_PORTS`), never started or stopped by an instance |
| topics, queues, consumer groups | own copy | two versions must never take each other's jobs | named per instance (`app.i<N>.jobs`, group `app-i<N>`), made by `bootstrap`, deleted by `teardown` |
| the scarce resource (a GPU) | shared, one at a time | it can't be split, and a busy machine can't run its service twice | the main checkout's service (a GPU worker with its own queue, or a lock file); an instance's jobs wait their turn |
| large model files | shared | read-only, gigabytes | hard links from the main checkout (`cp -al` into a temporary name, then `mv`) |

## The steps

- **`bootstrap`**: each member's dependencies (create-if-missing, a marker written only after
  success), the env files with the instance's ports, database name and topic prefix, the model
  files linked, the instance's topics made.
- **`start`**: check the shared services first (the broker, the GPU service: their ports answer),
  then the database, the API, the workers, and wait until each answers (the API's health URL, each
  worker's own ready signal: a line in its log, a heartbeat key). Its `{"instance": N, "urls": …}`
  names the API and any UI.
- **`stop`**: the workers first (each finishes or abandons its job: say which in the README), then
  the API, then the database.
- **`teardown`**: delete exactly the instance's topics and consumer groups, through the app's own
  management command, while the instance's venv and env files still exist; if that fails, stop and
  change nothing else. Then the database, the files, and `owner` last.
- **`update`** (the main checkout): a worker that holds a job is busy (`update_busy` answers 3,
  naming the job), so `update` refuses rather than kill it; an idle one is restarted after its
  member's dependencies are installed.

## Sharp edges

- **A worker started per instance must never join the main checkout's consumer group**: its group
  name comes from the instance's env file, never a default in the code. When the code has a
  default, the smallest change reads it from the environment (the writing guide's *A hard-coded
  port or URL*).
- **The GPU service's queue is shared**, so an instance's job names say whose they are
  (`i<N>`), and the README says how long a job waits behind the main checkout's.
- **The trial** starts the workers too, and the leak check looks for them: kill by PID file, and
  delete the topics in `teardown`, or the trial names what was left.
