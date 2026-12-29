# Which file arguments modules/desktop/nix-bwrapper shares with an app and what
# it turns them into, against a stand-in for the document portal that names each
# document after the file or folder it was given.
{ runCommand, writeShellScriptBin }:
let
  busctl = writeShellScriptBin "busctl" ''
    [[ -e $PORTAL_RUNS ]] || exit 1
    case " $* " in
      *" GetMountPoint "*) echo 'ay 0' ;;
      *" AddFull ahusas 1 "*)
        arguments=" $* "
        descriptor=''${arguments##* AddFull ahusas 1 }
        file=$(readlink "/proc/self/fd/''${descriptor%% *}")
        [[ $file != */refused.txt ]] || exit 1
        flags=1
        [[ ! -d $file ]] || flags=9
        [[ "$*" == *" $flags org.example.App 2 read write" ]] || exit 1
        file=''${file##*/}
        echo "asa{sv} 1 \"id-of-''${file//[ %]/_}\" 0"
        ;;
      *) exit 1 ;;
    esac
  '';
in
runCommand "nix-bwrapper-forward-files" { nativeBuildInputs = [ busctl ]; } ''
  export XDG_RUNTIME_DIR=$PWD/runtime PORTAL_RUNS=$PWD/portal-runs
  touch "$PORTAL_RUNS"
  mkdir -p seen elsewhere/folder
  touch seen/a.txt elsewhere/{b.txt,"c d%.txt"}
  ln -s b.txt elsewhere/link.txt
  # Another app may have planted it: it must not be followed.
  ln -s ../elsewhere/b.txt seen/link.txt
  documents=$XDG_RUNTIME_DIR/doc
  export HOME=$PWD/home
  mkdir -p "$HOME"/{.config/app,"my work"}
  touch "$HOME"/{a.txt,.config/app/b.txt,"my work/c.txt"}
  shared_part=file

  forward() {
    bash -euo pipefail ${../modules/desktop/nix-bwrapper/_forward-files.sh} \
      org.example.App "$shared_part" "$PWD/seen" "/other folder" -- "$@"
  }
  expect() {
    local given=$1 wanted=$2 got
    got=$(forward "$given" | tr '\0' '\n')
    if [[ $got != "$wanted" ]]; then
      echo "given:  $given"$'\n'"wanted: $wanted"$'\n'"got:    $got" >&2
      exit 1
    fi
  }

  expect "$PWD/seen/a.txt" "$PWD/seen/a.txt"
  expect "file://$PWD/seen/a.txt" "file://$PWD/seen/a.txt"
  expect "$PWD/seen/link.txt" "$PWD/seen/link.txt"
  expect "$PWD/elsewhere/b.txt" "$documents/id-of-b.txt/b.txt"
  expect "$PWD/seen/../elsewhere/b.txt" "$documents/id-of-b.txt/b.txt"
  expect elsewhere/b.txt "$documents/id-of-b.txt/b.txt"
  expect "file://$PWD/elsewhere/b.txt" "file://$documents/id-of-b.txt/b.txt"
  expect "$PWD/elsewhere/c d%.txt" "$documents/id-of-c_d_.txt/c d%.txt"
  expect "file://$PWD/elsewhere/c%20d%25.txt" "file://$documents/id-of-c_d_.txt/c%20d%25.txt"
  expect "$PWD/elsewhere/link.txt" "$documents/id-of-b.txt/b.txt"
  expect "file://$PWD/elsewhere/link.txt" "$documents/id-of-b.txt/b.txt"
  expect "$PWD/elsewhere/folder" "$PWD/elsewhere/folder"
  expect missing.txt missing.txt
  expect --option --option
  expect https://example.org/x https://example.org/x

  shared_part=folder
  expect "$PWD/seen/a.txt" "$PWD/seen/a.txt"
  expect "$PWD/elsewhere/b.txt" "$documents/id-of-elsewhere/elsewhere/b.txt"
  expect "$PWD/elsewhere/link.txt" "$documents/id-of-elsewhere/elsewhere/b.txt"
  expect "file://$PWD/elsewhere/c%20d%25.txt" \
    "file://$documents/id-of-elsewhere/elsewhere/c%20d%25.txt"
  expect "file://$PWD/elsewhere/folder/../b.txt" \
    "$documents/id-of-elsewhere/elsewhere/b.txt"
  expect "$HOME/my work/c.txt" "$documents/id-of-my_work/my work/c.txt"
  expect "file://$HOME/my%20work/c.txt" "file://$documents/id-of-my_work/my%20work/c.txt"
  # Shared alone: files in the home directory, hidden folders, the runtime
  # folder, and folders of another user (the store's, here).
  expect "$HOME/a.txt" "$documents/id-of-a.txt/a.txt"
  expect "$HOME/.config/app/b.txt" "$documents/id-of-b.txt/b.txt"
  mkdir -p "$documents/1"
  touch "$documents/1/d.txt"
  expect "$documents/1/d.txt" "$documents/id-of-d.txt/d.txt"
  store_file=${./nix-bwrapper-forward-files.nix}
  store_name=$(basename "$store_file")
  expect "$store_file" "$documents/id-of-$store_name/$store_name"
  shared_part=file

  # Another app may have planted them: a link to another folder is not followed,
  # nor is one above the file.
  ln -s "$HOME/.config/app/b.txt" elsewhere/away.txt
  ln -s "$HOME/.config/app" elsewhere/away
  ln -s ../seen elsewhere/to-seen
  for shared_part in file folder; do
    expect "$PWD/elsewhere/away.txt" "$PWD/elsewhere/away.txt"
    expect "$PWD/elsewhere/away/b.txt" "$PWD/elsewhere/away/b.txt"
    # Already visible to the app, so nothing is given away.
    expect "$PWD/elsewhere/to-seen/a.txt" "$PWD/seen/a.txt"
    expect "file://$PWD/elsewhere/to-seen/a.txt" "$PWD/seen/a.txt"
  done
  shared_part=file

  touch refused.txt
  if forward refused.txt; then
    echo "started without a file the portal refused" >&2
    exit 1
  fi

  rm "$PORTAL_RUNS"
  if forward --option; then
    echo "started without the document portal" >&2
    exit 1
  fi
  touch $out
''
