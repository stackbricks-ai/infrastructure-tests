# One internal address for AI models, with a key, a limit and a log for each team

`trial.sh` starts a one-node Kubernetes (k3s) with [LiteLLM](https://github.com/BerriAI/litellm) 1.116.0 as the gateway, PostgreSQL for keys and logs, and a small open model (qwen2.5:0.5b on Ollama, no graphics card) that stands in for a model provider. A door in front of the model asks for an invented "provider key". Three invented teams get a key each: `payments`, `webshop` and `interns`, the last with a very low spending limit. The model gets an invented price, because a local model costs nothing by itself.

We wrote the five pass marks down before the first test machine existed, and did not change them.

| Pass mark | Result on 30 December 2026 |
|---|---|
| 1. A team without a key is refused | **Passed.** 10 requests without a key and 10 with an invented key all got HTTP 401. None reached the model |
| 2. A team over its limit is stopped | **Passed.** `interns` got 4 answers until its limit was passed. The next 11 requests were all refused, and `payments` was served meanwhile |
| 3. Each request is logged with the team | **Passed.** 30 requests from two teams gave 30 rows within 10 seconds, each with the right team, key name, model, token count and time. The text of the question is not stored |
| 4. The provider's key is not visible to teams | **Passed.** We asked 331 addresses of the gateway with a team key. No answer, header or error message held the provider key. The administrator's model list does not show it either |
| 5. Nothing goes to other addresses, in 30 minutes with a restart | **Failed as we wrote it.** One connection left the machine. It came from Debian's own package service on the test machine, not from the gateway. The gateway tried 46 times to reach four outside services, and the network rule stopped every attempt |

More about mark 5, because the wording matters:

- The mark says "no connection leaves the machine". One did, to a Debian server, when the hourly service `apt-listchanges` ran. We had switched off Debian's two update timers and missed this third one. `trial.sh` now stops it too, but we have not measured again, so the mark stays failed.
- No connection from the gateway, the model or the database left the machine. The recording on the network card shows none to the addresses they tried.
- **The gateway does try.** With our settings it looked up `api.openai.com`, `docs.litellm.ai`, `raw.githubusercontent.com` and `www.ecb.europa.eu`. They appeared in the phase where we asked its status and information addresses (check 4), not in the 10 minutes with default settings before it. Only the network rule in `settings.yaml` kept them inside. The setting that tells it to use its built-in price list was not enough by itself.
- With default settings and no rule, in 10 minutes with a restart and 5 questions, one connection left: to `raw.githubusercontent.com`, for the price list.

What a team key can and cannot read, checked after the run:

- It cannot read another team's details, keys or spending (HTTP 401 or 403).
- It can read the list of models with their internal address and price. The provider key is not in it.
- A refused request also gets a row in the log. The 11 refusals of `interns` are there.

What we learned:

- **A limit is not exact.** The gateway checks the limit before a request and adds the cost after it. `interns` had a limit of 0.0005 and had spent 0.000624 when it was stopped. With slow or parallel requests the overshoot will be larger.
- **The refusal names the limit.** A team over its limit gets HTTP 422 with its spending and its limit in the message (`results/refusal.txt`).
- **The log holds no questions by default.** That is good for privacy and bad for an investigation. Storing them is a setting, and a decision for the customer.
- **None of the five marks needed the paid part.** The gateway's log named the paid licence only for functions outside the marks, such as lists of fine-tuning jobs and projects, which check 4 touched.
- **It changes fast.** Version 1.116.0 was one day old on the test day, and at start it reported a database change that was waiting. A customer needs a fixed version and a tested way to upgrade.

What this does not show:

- A real provider. The "provider key" was invented and the model was local. Prices, limits and logs with a cloud provider or a larger local model were not tested.
- More than one request at a time. All requests came one after another, from the machine itself.
- People. No sign-in page, no company directory, no person who creates or loses a key. The administrator key did everything.
- Encryption. Requests went over plain HTTP inside one machine.
- What happens when the database is down, or after a restore. The database had no disk of its own here.
- Whether the answers are any good. The model is small, and we only counted answers.
- Every address of the gateway. We asked every address in its own list that needs no further parameter, plus nine requests a team would send. Addresses with parameters were not tried.
- Hours of work. We measured machine time: 97 seconds until everything was ready, and 2,482 seconds for the whole run, most of it the two recordings. The gateway used 1.1 GB of memory and the model 1 GB.

Two earlier attempts stopped during setup, before any mark was measured: a missing tool on the fresh machine, and a connection that was refused right after a restart. Each attempt and the final run used a new machine. A short rehearsal on another machine found faults in our counting of network packets.

Run it with `./trial.sh` on a throwaway Linux machine with 4 processor cores, 6 GB of memory and 30 GB of disk. It installs k3s and takes about 45 minutes. All keys are made at the start and disappear with the machine. No key is written to `results`. In the published results the address of our local name server is replaced by a word.
