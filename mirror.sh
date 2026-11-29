#!/usr/bin/env bash

# https://gist.github.com/mohanpedala/1e2ff5661761d3abd0385e8223e16425#file-bash_strict_mode-md
set -uo pipefail

# ANSI color codes with examples
# https://gist.github.com/JBlond/2fea43a3049b38287e5e9cefc87b2124

INFO="\e[1;36m[INFO]\e[0m"
TICK="\e[1;32m✔︎\e[0m"

bail() {
	printf "\e[1;31m[ERR] $1 ✗\e[0m\n"
	exit $2
}

trim_text() {
	local text="$1"
	if (( ${#text} > 50 )); then
		printf "%s[..]" "${text:0:45}"
	else
		printf "%s" "$text"
	fi
}

check_envvar() {
	local error_message=$2
	if [[ -z ${!1:+x} ]]; then
		bail "$error_message" 2
	fi
}

check_program() {
	local program=$1
	local program_version
	program_version=$($program --version)
	if [ $? -ne 0 ]; then
		bail "$program program not found" 1
	fi
	printf "$INFO \e[0;34m%s\e[0m\n" "$(trim_text "$program_version")"
}

github() {
	local endpoint=$1

	local cache_file="github_$endpoint.json"
	cache_file=${cache_file//\//__}
	cache_file=${cache_file//\?/__}
	cache_file=${cache_file//\&/__}
	cache_file=${cache_file//\=/__}

	local resp
	resp=$(cat $cache_file 2> /dev/null)
	if [ $? -eq 0 ]; then
		>&2 printf "\e[0;35m(cached)\e[0m"
		echo $resp
		return 0
	fi

	resp=$(curl --no-progress-meter --fail \
		--header "Accept: application/vnd.github+json" \
		--header "Authorization: Bearer $PAT" \
		--header "X-GitHub-Api-Version: 2026-03-10" \
		  "https://api.github.com/$endpoint")
	if [ $? -ne 0 ]; then
		bail "Could not access GitHub endpoint $endpoint" 4
	fi

	cat <<< $resp > $cache_file
	echo $resp
}

check_envvar GITEA "\$GITEA instance not specified"
check_envvar TOKEN "\$TOKEN to authorize Gitea user not specified"
check_envvar PAT "\$PAT granting read-only access to GitHub repos not specified"

check_program curl
check_program jq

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
GH_USER_RESP=$(github "user")
GH_LOGIN=$(jq --raw-output '.login' <<< $GH_USER_RESP)
printf "\e[1;34m%s (%s)\e[0m $TICK\n" $GH_LOGIN "$(jq --raw-output '.name' <<< $GH_USER_RESP)"

printf "$INFO Fetching GitHub repos... "
REPOS=$(github "user/repos?affiliation=owner&per_page=100" | jq --raw-output '.[].html_url')
printf "\e[1;35m%s repos\e[0m $TICK\n" $(wc -w <<< $REPOS)

printf "$INFO Fetching GitHub gists... "
GISTS=$(github "gists" | jq --raw-output '.[].html_url')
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

			local repo_json
			repo_json=$(jq --raw-output --arg name "$repo_name" 'first(.data[] | select(.name == $name))' <<< $MIRRORS_RESP)
			if [ $? -ne 0 ]; then
				bail "Error while trying to find existing Gitea repo $repo_name" 5
			fi

			read repo_private repo_mirror repo_size branch_count default_branch <<< $(jq --raw-output '.private, .mirror, .size, .branch_count, .default_branch' <<< $repo_json)
			if [ "$repo_private" = "true" ]; then
				printf "\e[2m🔒\e[0m"
			fi
			if [ "$repo_mirror" = "true" ]; then
				printf "\e[2m⧉ \e[0m"
			else
				printf "\e[0;33m WARNING: repo is not MIRROR \e[0m"
			fi
			printf "\e[2m%s ⎇ %s (%s)\e[0m " "$(numfmt --to=si $(($repo_size * 1000)))" "$branch_count" "$default_branch"

			local branch_resp
			branch_resp=$(curl --no-progress-meter --fail --request GET \
				--url "http://$GITEA/api/v1/repos/$GITEA_USER/$repo_name/branches/$default_branch" \
				--header "Authorization: token $TOKEN")
			if [ $? -ne 0 ]; then
				bail "Could not retrieve default branch '$default_branch' for existing Gitea repo $repo_name" 5
			fi
			local commit_sha=$(jq --raw-output '.commit.id' <<< $branch_resp)
			local commit_message=$(jq --raw-output '.commit.message' <<< $branch_resp | head --lines 1)

			local trimmed_message=$(trim_text "$commit_message")

			printf "\e[2m%s %s\e[0m $TICK\n" "${commit_sha:0:7}" "$trimmed_message"
		else
			printf "not migrated, creating mirror... "
			mirror_repo $repo
		fi
	done
}

check_repos "📦" "repos" "$REPOS" "$(jq --raw-output '"https://github.com/acuarica/\(.data[].name).git"' <<< $MIRRORS_RESP)"
check_repos "📄" "gists" "$GISTS" "$(jq --raw-output '"https://gist.github.com/acuarica/\(.data[].name).git"' <<< $MIRRORS_RESP)"
