#!/usr/bin/env bash

set -o pipefail

INFO="\e[1;36m[INFO]\e[0m"
ERR="\e[1;31m[ERR]\e[0m"

CHECK="\e[1;32m✔︎\e[0m"
CROSS="\e[1;31m✗\e[0m"

if [[ -z "$GITEA" ]]; then
	printf "$ERR \$GITEA instance not specified $CROSS\n"
	exit 2
fi

if [[ -z "$TOKEN" ]]; then
	printf "$ERR \$TOKEN to authorize user not specified $CROSS\n"
	exit 2
fi

if [[ -z "$PAT" ]]; then
	printf "$ERR \$PAT to grant read-only access to GitHub repos not specified $CROSS\n"
	exit 2
fi



printf "$INFO Getting user info at Gitea instance %s: " $GITEA
USER=$(curl --no-progress-meter http://$GITEA/api/v1/user --header "Authorization: token $TOKEN")
if [ "$?" -ne 0 ]; then
	echo "could not find authenticated user"
	exit 3
fi
USERID="$(jq --raw-output '.id' <<< $USER)"
LOGIN="$(jq --raw-output '.login' <<< $USER)"
printf "\e[1;34m%s (uid %s)\e[0m $CHECK\n" $LOGIN $USERID

printf "$INFO Gitea's migrated repositories: "
MIRROR_LIST=$(curl --no-progress-meter "http://$GITEA/api/v1/repos/search?limit=100" --header "Authorization: token $TOKEN")
if [ "$?" -ne 0 ]; then
	echo "Could not find mirror list"
	exit 4
fi
MIRROR_NAMES=$(jq --raw-output '.data[].name' <<< $MIRROR_LIST)
MIRRORS=$(jq --raw-output '"https://github.com/acuarica/\(.data[].name).git"' <<< $MIRROR_LIST)
printf "\e[1;35m%s repos\e[0m $CHECK \e[2m%s\e[0m\n" $(wc -w <<< $MIRROR_NAMES) "$(cat <<< $MIRROR_NAMES)"

printf "$INFO Fetching GitHub's repository list... "
REPOS=$(gh repo list --json "url" --limit 100 | jq --raw-output '.[].url')
if [ "$?" -ne 0 ]; then
	echo "Could not find repo list"
	exit 5
fi
printf "\e[1;35m%s repos\e[0m $CHECK\n" $(wc -w <<< $REPOS)

mirror_repo() {
	local clone_url="$1"
	local repo_name="$(basename $clone_url)"
	curl --request POST \
  --url http://$GITEA/api/v1/repos/migrate \
  --header "Authorization: token $TOKEN" \
  --header 'Content-Type: application/json' \
  --data '{ "auth_password": "'$PAT'", "auth_username": "acuarica", "clone_addr": "'$clone_url'.git", "issues": true, "labels": true, "milestones": true, "mirror": true, "private": true, "pull_requests": true, "releases": true, "repo_name": "'$repo_name'", "service": "git", "uid": '$USERID', "wiki": true }'
	echo "repo migrated"
}

for repo in $REPOS
do
    printf "\360\237\223\246 %s: " "$repo"
	if [[ $MIRRORS =~ "$repo.git" ]]; then
        printf "\e[2mmirror already migrated\e[0m\n"
	else
        printf "not migrated, creating mirror... "
		mirror_repo $repo
	fi
done
