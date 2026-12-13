# Development Rules

- After code changes, run `scripts/check.sh` and the tests of what you changed; `scripts/test.sh` runs them all.
- It works out of the box: pick a default that works and measure it, rather than adding a setting.
- Data goes only to the engine the user chose; when it fails, say why instead of falling back to another service.
- User-facing copy: plain and short, no over-explaining, real anime or game examples, no list of models.
- Never commit or push unless asked.
- When opening an issue or pull request with AI assistance, end its body with a short line naming the model and harness (for example, `AI disclosure: <Model> via <Harness>`).
