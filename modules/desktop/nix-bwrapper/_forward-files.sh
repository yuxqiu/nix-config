# forward-files APP_ID file|folder VISIBLE_FOLDER... -- ARGUMENT...
#
# Prints the arguments, NUL-terminated, as the sandboxed app APP_ID can use
# them. A file (path or file:// URI) outside the folders the app sees is shared
# with it through the document portal, as `flatpak run --file-forwarding` does,
# and replaced by its path there. The app gets that one file, or with `folder`
# everything in the file's folder if may_share_folder allows it, to read and
# write.

app_id=$1
shared_part=$2
shift 2
visible_folders=()
while [[ $1 != -- ]]; do
  visible_folders+=("$1")
  shift
done
shift

is_visible() {
  local folder
  for folder in "${visible_folders[@]}"; do
    [[ $1 == "$folder"/* ]] && return 0
  done
  return 1
}

# Whether an app may get the whole folder of a file. Not the home directory; nor
# hidden folders, where a file can start programs outside the sandbox; nor the
# session's runtime folder, whose shared documents the portal refuses to share
# as folders; nor folders of another user, like /tmp, where unrelated programs
# keep files.
may_share_folder() {
  [[ ! $1 -ef $HOME && $1 != */.* && $1/ != "$XDG_RUNTIME_DIR"/* && -O $1 && -r $1 ]]
}

# Prints the ID of the file or folder in the document portal.
share() {
  local file reply id flags
  exec {file}<"$1"
  # An app that got the folder may have put a link there since the check below.
  [[ $(readlink "/proc/self/fd/$file") == "$1" ]] || return 1
  # The portal's AddFull flags. 1: reuse an existing ID, 8: it is a folder.
  flags=1
  [[ ! -d $1 ]] || flags=9
  reply=$(busctl --user call org.freedesktop.portal.Documents \
    /org/freedesktop/portal/documents org.freedesktop.portal.Documents \
    AddFull ahusas 1 "$file" "$flags" "$app_id" 2 read write)
  exec {file}<&-
  # asa{sv} 1 "ID" ...
  read -r _ _ id _ <<<"$reply"
  id=${id//\"/}
  [[ -n $id ]] || return 1
  printf '%s' "$id"
}

# The document portal mounts its folder when it starts, and an app started
# before that would never see the files chosen in a file dialog.
if ! busctl --user call org.freedesktop.portal.Documents \
  /org/freedesktop/portal/documents org.freedesktop.portal.Documents \
  GetMountPoint > /dev/null; then
  echo "$app_id: the document portal is not running" >&2
  exit 1
fi

for argument; do
  if [[ $argument == file:///* ]]; then
    encoded=${argument#file://}
    printf -v path '%b' "${encoded//%/\\x}"
    prefix=file://
  else
    path=$argument
    encoded=
    prefix=
  fi

  # Options, links and names of files that don't exist yet stay as they are.
  if [[ $path == -* || ! -e $path ]]; then
    printf '%s\0' "$argument"
    continue
  fi

  given_path=$path
  path=$(realpath --no-symlinks -- "$path")
  # An app that got a whole folder can put links in it that lead anywhere, so
  # a link is followed only to a file next to it or one the app sees already.
  # The app gets the path of any other, which it can't open.
  target=$(realpath -- "$path")
  folder=${path%/*}
  if ! is_visible "$path" && is_visible "$target"; then
    printf '%s\0' "$target"
  elif [[ -f $path && ${target%/*} == "$folder" ]] && ! is_visible "$path"; then
    if [[ $shared_part == folder ]] && may_share_folder "$folder"; then
      shared=$folder
      encoded_parent=${encoded%/*/*}
    else
      shared=$target
      encoded_parent=${encoded%/*}
    fi
    if ! id=$(share "$shared"); then
      echo "$app_id: could not share $shared with the sandboxed app" >&2
      exit 1
    fi
    if [[ -n $encoded && $given_path == "$target" ]]; then
      printf '%s\0' "file://$XDG_RUNTIME_DIR/doc/$id/${encoded#"$encoded_parent"/}"
    else
      printf '%s\0' "$XDG_RUNTIME_DIR/doc/$id/${target#"${shared%/*}"/}"
    fi
  else
    printf '%s\0' "$prefix${encoded:-$path}"
  fi
done
