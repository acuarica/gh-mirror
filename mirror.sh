#!/usr/bin/env bash

set -o pipefail

# ANSI color codes with examples
# https://gist.github.com/JBlond/2fea43a3049b38287e5e9cefc87b2124

INFO="\e[1;36m[INFO]\e[0m"
TICK="\e[1;32m✔︎\e[0m"

bail() {
	printf "\e[1;31m[ERR] $1 ✗\e[0m\n"
	exit $2
}


CURL_VERSION=$(curl --version)
if [ $? -ne 0 ]; then
	bail "curl program not found" 1
fi
printf "$INFO \e[0;34m%s\e[0m\n" "$(head --lines 1 <<< "$CURL_VERSION")"

JQ_VERSION=$(jq --version)
if [ $? -ne 0 ]; then
	bail "jq program not found" 1
fi
printf "$INFO \e[0;34m%s\e[0m\n" "$JQ_VERSION"

if [[ -z "$GITEA" ]]; then
	bail "\$GITEA instance not specified" 2
fi

if [[ -z "$TOKEN" ]]; then
	bail "\$TOKEN to authorize Gitea user not specified" 2
fi

if [[ -z "$PAT" ]]; then
	bail "\$PAT granting read-only access to GitHub repos not specified" 2
fi

set -u

printf "$INFO Getting user info at Gitea instance \e[0;33m%s\e[0m: " $GITEA
GITEA_USER_RESP=$(curl --no-progress-meter --fail http://$GITEA/api/v1/user --header "Authorization: token $TOKEN")
if [ $? -ne 0 ]; then
	bail "Could not find authenticated user" 3
fi
GITEA_USER="$(jq --raw-output '.login' <<< $GITEA_USER_RESP)"
GITEA_UID="$(jq --raw-output '.id' <<< $GITEA_USER_RESP)"
printf "\e[1;34m%s (uid %s)\e[0m $TICK\n" $GITEA_USER $GITEA_UID

printf "$INFO Gitea migrated repositories: "
MIRRORS_RESP=$(curl --no-progress-meter --fail "http://$GITEA/api/v1/repos/search?limit=100" --header "Authorization: token $TOKEN")
if [ $? -ne 0 ]; then
	bail "Could not find mirror list" 3
fi
MIRROR_NAMES=$(jq --raw-output '.data[].name' <<< $MIRRORS_RESP)
printf "\e[1;35m%s repos\e[0m $TICK \e[2m%s\e[0m\n" $(wc -w <<< $MIRROR_NAMES) "$(echo $MIRROR_NAMES)"

printf "$INFO Fetching GitHub authenticated user... "
GH_USER_RESP=$(curl --no-progress-meter --fail \
		--header "Accept: application/vnd.github+json" \
		--header "Authorization: Bearer $PAT" \
		--header "X-GitHub-Api-Version: 2026-03-10" \
		  https://api.github.com/user)
if [ $? -ne 0 ]; then
	bail "Could not find GitHub authenticated user" 4
fi
GH_LOGIN=$(jq --raw-output '.login' <<< $GH_USER_RESP)
printf "\e[1;34m%s (%s)\e[0m $TICK\n" $GH_LOGIN "$(jq --raw-output '.name' <<< $GH_USER_RESP)"

printf "$INFO Fetching GitHub repos... "
REPO_RESP=$(curl --no-progress-meter --fail \
		--header "Accept: application/vnd.github+json" \
		--header "Authorization: Bearer $PAT" \
		--header "X-GitHub-Api-Version: 2026-03-10" \
		"https://api.github.com/user/repos?affiliation=owner&per_page=100")
if [ $? -ne 0 ]; then
	bail "Could not find repo list" 4
fi
REPOS=$(jq --raw-output '.[].html_url' <<< $REPO_RESP)
printf "\e[1;35m%s repos\e[0m $TICK\n" $(wc -w <<< $REPOS)

printf "$INFO Fetching GitHub gists... "
GIST_RESP=$(curl --no-progress-meter --fail \
		--header "Accept: application/vnd.github+json" \
		--header "Authorization: Bearer $PAT" \
		--header "X-GitHub-Api-Version: 2026-03-10" \
		"https://api.github.com/gists")
if [ $? -ne 0 ]; then
	bail "Could not find gist list" 4
fi
GISTS=$(jq --raw-output '.[].html_url' <<< $GIST_RESP)
printf "\e[1;35m%s gists\e[0m $TICK\n" $(wc -w <<< $GISTS)


mirror_repo() {
	local clone_url="$1"
	local repo_name="$(basename $clone_url)"
	curl --request POST \
		--url http://$GITEA/api/v1/repos/migrate \
		--header "Authorization: token $TOKEN" \
		--header 'Content-Type: application/json' \
		--data '{ "auth_password": "'$PAT'", "auth_username": "'$GH_LOGIN'", "clone_addr": "'$clone_url'.git", "issues": true, "labels": true, "milestones": true, "mirror": true, "private": true, "pull_requests": true, "releases": true, "repo_name": "'$repo_name'", "service": "git", "uid": '$GITEA_UID', "wiki": true }'
	echo "repo migrated"
}

trim_msg() {
	local message="$1"
	if (( ${#message} > 50 )); then
		printf "%s[..]" "${message:0:45}"
	else
		printf "%s" "$message"
	fi
}

check_repos() {
	local icon="$1"
	local label="$2"
	local repos="$3"
	local mirrors="$4"

	printf "$INFO Checking GitHub $label...\n"
	for repo in $repos
	do
		local repo_name="$(basename $repo)"
		printf "$icon $repo_name: "
		if [[ $mirrors =~ "$repo.git" ]]; then
			printf "\e[0;32mmirror migrated\e[0m "

			#local repo_resp=$(curl --no-progress-meter --fail --request GET \
			#	--url "http://$GITEA/api/v1/repos/$GITEA_USER/$repo_name" \
			#	--header "Authorization: token $TOKEN")
			#if [ $? -ne 0 ]; then
			#	bail "Could not retrieve info for existing repo $repo" 5
			#fi
			#local default_branch=$(jq --raw-output '.default_branch' <<< $repo_resp)

			local default_branch
			default_branch=$(jq --raw-output --arg name "$repo_name" 'first(.data[] | select(.name == $name)) | .default_branch' <<< $MIRRORS_RESP)
			if [ $? -ne 0 ]; then
				bail "Error while trying to find default branch for existing Gitea repo $repo_name" 5
			fi
			if [[ -z "$default_branch" ]]; then
				bail "Could not find default branch for existing Gitea repo $repo_name" 5
			fi
			printf "\e[2m(%s)\e[0m " "$default_branch"

			local branch_resp=$(curl --no-progress-meter --fail --request GET \
				--url "http://$GITEA/api/v1/repos/$GITEA_USER/$repo_name/branches/$default_branch" \
				--header "Authorization: token $TOKEN")
			if [ $? -ne 0 ]; then
				bail "Could not retrieve default branch $default_branch for existing repo $repo" 5
			fi
			local commit_sha=$(jq --raw-output '.commit.id' <<< $branch_resp)
			local commit_message=$(jq --raw-output '.commit.message' <<< $branch_resp | head --lines 1)

			#local commit_resp=$(curl --no-progress-meter --fail --request GET \
			#	--url "http://$GITEA/api/v1/repos/$GITEA_USER/$repo_name/commits?limit=1" \
			#	--header "Authorization: token $TOKEN")
			#if [ $? -ne 0 ]; then
			#	bail "Could not retrieve commit for existing repo $repo" 5
			#fi
			#local commit_sha=$(jq --raw-output '.[0].sha' <<< $commit_resp)
			#local commit_message=$(jq --raw-output '.[0].commit.message' <<< $commit_resp | head --lines 1)
			local trimmed_message=$(trim_msg "$commit_message")

			printf "\e[2m%s %s\e[0m $TICK\n" "${commit_sha:0:7}" "$trimmed_message"
		else
			printf "not migrated, creating mirror... "
			mirror_repo $repo
		fi
	done
}

check_repos "📦" "repos" "$REPOS" "$(jq --raw-output '"https://github.com/acuarica/\(.data[].name).git"' <<< $MIRRORS_RESP)"
check_repos "📄" "gists" "$GISTS" "$(jq --raw-output '"https://gist.github.com/acuarica/\(.data[].name).git"' <<< $MIRRORS_RESP)"
