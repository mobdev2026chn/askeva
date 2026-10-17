@echo off
SET PATH=E:\Git\cmd;E:\Git\bin;%PATH%
SET GIT_SSH_COMMAND=ssh -o StrictHostKeyChecking=no

echo Git version:
git --version

echo.
echo Setting remote to SSH...
git -C "D:\Projects\askeva-main\askeva-main" remote set-url origin git@github.com:mobdev2026chn/askeva.git

echo.
echo Pushing to GitHub...
git -C "D:\Projects\askeva-main\askeva-main" push -u origin main

echo.
echo DONE!
