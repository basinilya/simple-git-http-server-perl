# Local Git HTTP server

This server uses Perl and `HTTP::Daemon` bundled with Git for Windows to run `git http-backend`. It listens only on `127.0.0.1` and supports Git smart HTTP clone, fetch and push.

From Git Bash, create a new bare repository and enable HTTP pushes:

```bash
mkdir -p "$HOME/git-http-repos"
git init --bare "$HOME/git-http-repos/project.git"
git --git-dir="$HOME/git-http-repos/project.git" config http.receivepack true
```

From the workspace root, start the server:

```bash
perl git-server/git-http-server.pl "$HOME/git-http-repos" 8085
```

The port is optional and defaults to `8085`. The repository URL is `http://127.0.0.1:8085/project.git`. Clone it or configure it as a remote and push a branch with upstream tracking. Stop the server with Ctrl+C.

From PowerShell, the user-wide Git Bash launcher can also start it:

```powershell
$repositoryRoot = Join-Path $env:USERPROFILE 'git-http-repos'
& "$env:USERPROFILE\.copilot\skills\run-git-bash\scripts\run-in-git-bash.ps1" `
  -c 'perl git-server/git-http-server.pl "$1" "$2"' ignored $repositoryRoot 8085
```

The repository root must already exist. Repository names must end in `.git`; URL-encode spaces. Git's normal server-side hooks run on push.

This is for local testing only: it has no authentication or TLS, and any local process can access the repositories it serves. Pushes are allowed only where `http.receivepack` is enabled. It processes one request at a time and buffers request and response bodies in memory and temporary files, so it is unsuitable for untrusted clients or large repositories. Do not expose it to a network.