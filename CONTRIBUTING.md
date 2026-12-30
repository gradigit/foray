# Contributing

Themes, fixes and ideas are welcome.

- **A theme:** add its folder to `Resources/Themes`. The [theme guide](.claude/skills/foray-theme/SKILL.md) says how to make one. Include only work and fonts you may give away under the MIT licence or the OFL.
- **A fix:** open a pull request that says what was wrong and how you checked it. Add a test if you can.
- **A new feature:** open an issue first, so nobody writes something that won't fit.

Coding agents are fine to use. [AGENTS.md](AGENTS.md) tells them, and you, how the code is laid out.

Two rules matter most:

1. **Typing stays instant.** Nothing may touch the disk, the network or another program while someone types. `Foray --bench-keys classic` measures it.
2. **Korean keeps working,** composed letter by letter and typed on the wrong layout.

```sh
swift test
scripts/build-app && open build/Foray.app
```

Your own build is a separate app to macOS, so it asks for its permissions again.

To report a security problem, use **Report a vulnerability** on the repository's Security page instead of a public issue.
