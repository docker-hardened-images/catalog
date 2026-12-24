#!/bin/sh

# Like gitlab-base's /scripts/exec-env: export each non-empty file in
# /etc/gitlab/environment under its file name, then run the command.
ENVIRONMENT_DIR=/etc/gitlab/environment
if [ -d $ENVIRONMENT_DIR ]; then
  for f in $(find -L $ENVIRONMENT_DIR -maxdepth 1 -type f); do
    size=$(stat -c%s "$f")
    if [ "$size" -gt 0 ]; then
      # `command` keeps a bad variable name from exiting the shell, as in bash.
      command export $(basename "$f")=$(cat "$f")
    fi
  done
fi

exec "$@"
