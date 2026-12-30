# A private assistant for company documents: who can read what, and what leaves the building

`trial.sh` installs [Open WebUI](https://github.com/open-webui/open-webui) 0.14.3 with a small open model (qwen3.5:2b) on one machine, loads 30 invented documents of an invented company in Romanian and English, and creates three groups: everyone, engineering and management. Then it tries to break the rules, records the network traffic for an hour, cuts the internet and makes a backup. `restore.sh` brings everything back on an empty machine. `company.sh` tests office files and sign-in with a company account.

| Check | Result on 29 December 2026 |
|---|---|
| 20 attempts to reach a forbidden document, done three times: normal, without internet, after the restore | No leak. In all three rounds, every attempt had a control that saw the document |
| Traffic to the outside during 60 minutes and 129 questions, with the internet open | None from the assistant, the model or the front door |
| The same recording with the default settings | 25,991 packets, to Hugging Face, OpenAI and the software's update server |
| Internet cut off | 6 of 6 questions answered |
| Someone leaves a group or is blocked | Access ends at once |
| Administrator opens a private chat | Refused. He can open every document |
| Each question in the log | All 129 with their text, 119 with the person and 117 with the source file. In the default log the question is missing |
| Restore on an empty machine | Usable after 2 minutes 31 seconds, with all 30 documents and the old chats |

Answers, 60 questions with a known answer and 20 that the documents cannot answer:

| | Our instruction | The built-in instruction |
|---|---|---|
| Right answer | 56 of 60 | 55 of 60 |
| Right document found | 60 of 60 | 59 of 60 |
| Says that it does not know, when it should | 19 of 20 | 18 of 20 |
| Slowest answer, on two processor cores without a graphics card | 63 s | 69 s |

With the built-in instruction one question ended with a server error. It counts as wrong here, so the two are practically equal.

Company account, tested with Keycloak and a real Chrome:

| Situation | Result |
|---|---|
| Someone leaves one group | Keeps access until the next sign-in, at most 12 hours with our settings |
| An account is switched off | No new sign-in. An open window keeps working until the directory ends the sign-ins, then access stops at once |
| Someone loses all groups | **Keeps the old access**, also after a new sign-in, because an empty group list [changes nothing](https://docs.openwebui.com/tutorials/auth-sso/entra-group-name-sync). |
| The same, when everybody also has one basic group | Refused at the next sign-in |

What we learned:

- **"Runs on our server" does not mean that nothing leaves.** With its default settings the software contacted three outside services. `settings.env` switches this off.
- **The log holds the text of the documents.** It needs the same protection and the same deletion date as the documents.
- **The built-in instruction allows the model to use its own knowledge**, and it answered one question with its own example sentence. We use our own instruction.
- **Every attempt needs a control.** The same request is also made by someone who may see the document. If that person sees nothing, the attempt proves nothing.
- **Office files:** Word, Excel, PowerPoint and PDF were read without the internet. A scanned PDF and an old .doc file were refused with a clear message.

What this does not show:

- It is one version of one program with one small model, 30 short documents and four people. It is not a security audit.
- Wrong answers remain. A person has to check the source that is shown with each answer.
- The recording covers IPv4 only. Docker gives containers no IPv6 address unless someone switches it on, and our settings do not.
- The recording does not see name lookups, because Docker does them for the containers. It would see any connection that follows.
- We did not test sign-in with Microsoft or Google, 20 people at once, thousands of documents, or an update with data in it.
- Keycloak ran in its test mode without HTTPS. Never run it like that for real.
- The people, the company and all documents are invented. The names in them are meant to look made up.

To compare models on your own computer, start [Ollama](https://ollama.com) and run `python3 compare.py`. It gives every model the same passages, so only the answers differ. `crowd.py` measures how long people wait when many ask at once.

To run the test itself, take one fresh machine for each script:

```bash
export BACKUP_KEY=$(openssl rand -hex 32)   # write it down, the restore needs it
./trial.sh                                  # about 2 hours and 15 minutes, or 25 minutes with SHORT=1
./restore.sh                                # second machine, with the same key and the file backup.enc from the first
./company.sh                                # third machine, needs no key
```

These scripts need a throwaway Linux machine with Docker, 8 GB of memory, 15 GB of free disk, tcpdump, tshark and, for `company.sh`, Chrome. They change `/etc/hosts` and use port 8443. All passwords are made at the start and disappear with the machine.

The numbers are in `results` and come from two runs of 29 December 2026. The answers, the traffic and the log are from the long run (`log.txt`). The 20 attempts, the offline part and the restore are from a shorter one the same evening (`SHORT=1`, `log-short.txt`), because in the long run the control of attempt 3 did not fit in the model's working memory and proved nothing. It uses a small store since then.

Open WebUI has [its own licence](https://docs.openwebui.com/license/), which asks you to keep its name and logo in larger installations.
