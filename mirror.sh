#!/usr/bin/env bash

# https://gist.github.com/mohanpedala/1e2ff5661761d3abd0385e8223e16425#file-bash_strict_mode-md
set -uo pipefail

# ANSI color codes with examples
# https://gist.github.com/JBlond/2fea43a3049b38287e5e9cefc87b2124

INFO="\e[1;36m[INFO]\e[0m"
TICK="\e[1;32m✔︎\e[0m"

bail() {
	>&2 printf "\e[1;31m[ERROR] $1 ✗\e[0m\n"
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

get_envvar() {
	if [[ -z ${!1:+x} ]]; then
		exit 1
	fi
	printf "%s" ${!1}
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

curl_get() {
	local url=$1

	local url_noproto="${url#*://}"

	local cache_dir="${url_noproto%%/*}"
	cache_dir="${cache_dir//:/__}"
	cache_dir="${cache_dir//\./_}"
	cache_dir=".cache/$cache_dir"

	local filename="${url_noproto#*/}"
	filename=${filename//\//_}
	filename=${filename//\?/__}
	filename=${filename//\&/__}
	filename=${filename//\=/_}

	local cache_file="$cache_dir/$filename.json"

	local resp

	if [[ -n ${MIRROR_TRACE+x} ]]; then
		resp=$(cat $cache_file 2> /dev/null)
		if [ $? -eq 0 ]; then
			>&2 printf "\e[0;35m(cached)\e[0m"
			cat <<< $resp
			return 0
		fi
	fi

	resp=$(curl --no-progress-meter --fail "${@:2}" "$url") || exit $?
	if [[ -n ${MIRROR_TRACE+x} ]]; then
		>&2 printf "\e[0;35m(caching)\e[0m"
		mkdir -p "$cache_dir" || exit $?
		cat <<< $resp > $cache_file
	fi
	cat <<< $resp
}

gitea() {
	local endpoint=$1
	curl_get "$GITEA/api/v1/$endpoint" \
		--header "Authorization: token $TOKEN"
}

github() {
	local endpoint=$1
	curl_get "https://api.github.com/$endpoint" \
		--header "Accept: application/vnd.github+json" \
		--header "Authorization: Bearer $PAT" \
		--header "X-GitHub-Api-Version: 2026-03-10"
}

if [ $# -gt 1 ]; then
	bail "Expected at most 1 positional argument, got $#" 1
fi

if [ $# -eq 1 ]; then
	REMOTE="$1_"
else
	REMOTE=""
fi

GITEA=$(get_envvar "${REMOTE}GITEA") || bail "\$${REMOTE}GITEA instance not specified" $?
TOKEN=$(get_envvar "${REMOTE}TOKEN") || bail "\$${REMOTE}TOKEN to authorize Gitea user not specified" $?
PAT=$(get_envvar "${REMOTE}PAT") || bail "\$${REMOTE}PAT granting read-only access to GitHub repos not specified" $?

check_program curl
check_program jq

printf "$INFO Getting user info at Gitea instance \e[0;33m%s\e[0m: " $GITEA
GITEA_USER_IN=$(gitea "user" | jq --raw-output '"\(.login) \(.id)"' ) || bail "Could not find Gitea authenticated user" $?
read GITEA_USER GITEA_UID <<< $GITEA_USER_IN
printf "\e[1;34m%s (uid %s)\e[0m $TICK\n" $GITEA_USER $GITEA_UID

printf "$INFO Gitea migrated repositories: "
MIRRORS_RESP=$(gitea "repos/search?limit=100") || bail "Could not find mirror list" $?
MIRROR_NAMES=$(jq --raw-output '.data[].name' <<< $MIRRORS_RESP)
printf "\e[1;35m%s repos\e[0m $TICK \e[2m%s\e[0m\n" $(wc -w <<< $MIRROR_NAMES) "$(echo $MIRROR_NAMES)"

printf "$INFO Fetching GitHub authenticated user... "
GH_USER_IN=$(github "user" | jq --raw-output '"\(.login) \(.name)"') || bail "Could not retrieve GitHub authenticated user" $?
read GH_LOGIN GH_NAME <<< $GH_USER_IN
printf "\e[1;34m%s (%s)\e[0m $TICK\n" $GH_LOGIN "$GH_NAME"

printf "$INFO Fetching GitHub repos... "
REPOS=$(github "user/repos?affiliation=owner&per_page=100" | jq --raw-output '.[] | "\(.html_url) \(.archived)"') || bail "Could not fetch GitHub repo list" $?
printf "\e[1;35m%s repos\e[0m $TICK\n" $(wc -l <<< "$REPOS")

printf "$INFO Fetching GitHub gists... "
GISTS=$(github "gists" | jq --raw-output '.[] | "\(.html_url) true"') || bail "Could not fetch GitHub gist list" $?
printf "\e[1;35m%s gists\e[0m $TICK\n" $(wc -l <<< "$GISTS")


mirror_repo() {
	local clone_url="$1"
	local repo_name="$(basename $clone_url)"
	curl --request POST \
		--url "$GITEA/api/v1/repos/migrate" \
		--header "Authorization: token $TOKEN" \
		--header 'Content-Type: application/json' \
		--data '{ "auth_password": "'$PAT'", "auth_username": "'$GH_LOGIN'", "clone_addr": "'$clone_url'.git", "issues": true, "labels": true, "milestones": true, "mirror": true, "private": true, "pull_requests": true, "releases": true, "repo_name": "'$repo_name'", "service": "git", "uid": '$GITEA_UID', "wiki": true }'
	printf "repo migrated $TICK\n"
}

check_repos() {
	local icon="$1"
	local repos="$2"
	local url_jq_expr="$3"

	local label=$(awk '{print tolower($0)}' <<< $repos)
	local mirrors=$(jq --raw-output \"$url_jq_expr\"  <<< $MIRRORS_RESP)

	printf "$INFO Checking GitHub $label...\n"
	while read repo archived; do
		local repo_name="$(basename $repo)"
		local archived_label=$([[ $archived = "true" ]] && printf "\e[2m⌸\e[0m" || printf "⚡︎")

		printf "$icon $repo_name $archived_label: "
		if [[ $mirrors =~ "$repo.git" ]]; then
			printf "\e[0;32mmirror migrated\e[0m "

			local repo_json
			repo_json=$(jq --raw-output --arg name "$repo_name" 'first(.data[] | select(.name == $name))' <<< $MIRRORS_RESP)
			if [ $? -ne 0 ]; then
				bail "Error while trying to find existing Gitea repo $repo_name" 5
			fi

			read repo_private repo_mirror repo_size branch_count default_branch mirror_interval <<< $(jq --raw-output '"\(.private) \(.mirror) \(.size) \(.branch_count) \(.default_branch) \(.mirror_interval)"' <<< $repo_json)
			if [ "$repo_private" = "true" ]; then
				printf "\e[2m🔒\e[0m"
			fi
			if [ "$repo_mirror" = "true" ]; then
				printf "\e[2m⧉ \e[0m"
				if [ "$mirror_interval" != "null" ]; then
					printf "\e[2m%s\e[0m " "$mirror_interval"
				fi
			else
				printf "\e[0;33m WARNING: repo is not a MIRROR \e[0m"
			fi

			printf "\e[2m%s\e[0m " "$(numfmt --to=si $(($repo_size * 1000)))"

			if [ "$branch_count" != "null" ]; then
				printf "\e[2m⎇ %s\e[0m " "$branch_count"
			fi

			printf "\e[2m(%s)\e[0m " "$default_branch"

			local branch_resp
			branch_resp=$(gitea "repos/$GITEA_USER/$repo_name/branches/$default_branch") || bail "Could not retrieve default branch '$default_branch' for existing Gitea repo $repo_name" $?
			read commit_sha commit_message <<< $(jq --raw-output '"\(.commit.id) \(.commit.message)"' <<< $branch_resp)
			local trimmed_message=$(trim_text "$commit_message")

			printf "\e[2m%s %s\e[0m $TICK\n" "${commit_sha:0:7}" "$trimmed_message"
		else
			printf "\e[0;33mnot migrated, creating mirror...\e[0m "
			mirror_repo $repo
		fi
	done <<< "${!repos}"
}

check_repos "📦" REPOS 'https://github.com/acuarica/\(.data[].name).git'
check_repos "📄" GISTS 'https://gist.github.com/acuarica/\(.data[].name).git'
