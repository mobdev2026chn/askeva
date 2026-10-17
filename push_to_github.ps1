$env:GIT_SSH_COMMAND = "ssh -o StrictHostKeyChecking=no"
$git = "E:\Git\bin\git.exe"

Set-Location "D:\Projects\askeva-main\askeva-main"

Write-Host "Git version: $(& $git --version)"
Write-Host "Switching remote to SSH..."
& $git remote set-url origin git@github.com:mobdev2026chn/askeva.git
Write-Host "Remote: $(& $git remote get-url origin)"

Write-Host "Pushing to GitHub via SSH..."
& $git push -u origin main 2>&1
Write-Host "PUSH COMPLETE!"
