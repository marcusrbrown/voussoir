#!/bin/bash
# Builds a commit of main in a checkout of its own, for Updater.swift. Usage: update.sh <repository> <folder> <commit>
# VOUSSOIR_SIGNER names the certificate to sign with.
# The app ends up in <folder>/built. The checkout stays, so the next build is quick.
set -euo pipefail
REPOSITORY="$1" FOLDER="$2" COMMIT="$3"

# Without them, git and swift only open a window that offers to install them.
xcode-select -p > /dev/null 2>&1 || { echo "Xcode or its command line tools are missing" >&2; exit 1; }

cd "$FOLDER"
rm -rf built clone
if [ ! -d source/.git ]; then
  git clone --quiet --no-checkout "$REPOSITORY" clone
  rm -rf source
  mv clone source
fi
cd source
git fetch --quiet origin main
git merge-base --is-ancestor "$COMMIT" FETCH_HEAD || { echo "$COMMIT is not on main" >&2; exit 1; }
git checkout --quiet --force --detach "$COMMIT"
# What git ignores stays: the engine and what is built already.
git clean --quiet --force -d
# The valid certificate of that name. An expired one can still be around.
IDENTITY="$(security find-identity -v -p codesigning | awk -v name="\"$VOUSSOIR_SIGNER\"" 'index($0, name) && !found { print $2; found = 1 }')"
VOUSSOIR_SIGN_IDENTITY="${IDENTITY:-$VOUSSOIR_SIGNER}" scripts/build-app.sh release
mkdir ../built
cp -cRp build/Voussoir.app ../built/Voussoir.app 2> /dev/null || ditto build/Voussoir.app ../built/Voussoir.app
