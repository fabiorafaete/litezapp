#!/usr/bin/env bash
# Builds sqlcipher.dll and libcrypto-3-x64.dll from the official source code.
#
#   bash tools/build_sqlcipher.sh <work folder>
#
# The result is <work folder>/sqlcipher-<version>-openssl-<version>-x64.zip, for the bin-dlls release.
# It runs in the Git Bash of Windows and needs the gcc of MinGW-w64, the same that Nim uses. See docs/dlls.md.
set -euo pipefail

SQLCIPHER=4.22.0
SQLCIPHER_SHA256=da37fa00352b7f95fbea49edbe564bceb6279ba780fe011caf6c3bf4d9807089
OPENSSL=3.5.10   # long-term support until April 2030
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03

mkdir -p "${1:?usage: build_sqlcipher.sh <work folder>}"
cd "$1"
WORK=$(pwd)          # /c/..., because tar takes the C: of C:/ for a remote computer
MAKE=$(command -v mingw32-make || command -v make)
JOBS=${JOBS:-$(nproc)}

get() {  # name, address, SHA-256
  [ -f "$1" ] || curl -sSfL --retry 3 -o "$1" "$2"
  echo "$3  $1" | sha256sum -c -
}
get openssl.tar.gz "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL/openssl-$OPENSSL.tar.gz" "$OPENSSL_SHA256"
get sqlcipher.tar.gz "https://github.com/sqlcipher/sqlcipher/archive/refs/tags/v$SQLCIPHER.tar.gz" "$SQLCIPHER_SHA256"
rm -rf "openssl-$OPENSSL" "sqlcipher-$SQLCIPHER" perl out
tar xzf openssl.tar.gz
tar xzf sqlcipher.tar.gz
mkdir -p out perl/Locale/Maketext perl/ExtUtils perl/Pod

# The Perl that comes with Git lacks three modules that OpenSSL loads. It only uses these parts of them.
cat > perl/Locale/Maketext/Simple.pm <<'EOF'
package Locale::Maketext::Simple;
sub import {
  my $caller = caller;
  no strict 'refs';
  *{"${caller}::loc"} = sub { my $text = shift; $text =~ s/%(\d+)/$_[$1 - 1]/g; $text };
  *{"${caller}::loc_lang"} = sub { 1 };
}
1;
EOF
cat > perl/ExtUtils/MakeMaker.pm <<'EOF'
package ExtUtils::MakeMaker;
package MM;
sub maybe_command { my (undef, $file) = @_; return -f $file && -x $file ? $file : undef }
1;
EOF
cat > perl/Pod/Usage.pm <<'EOF'
package Pod::Usage;
sub import { no strict 'refs'; *{caller() . "::pod2usage"} = sub { die "no help in this build\n" } }
1;
EOF

echo "== OpenSSL $OPENSSL"
cd "$WORK/openssl-$OPENSSL"
export PERL5LIB=../perl   # relative: make would turn /c/... into C:/..., and Perl splits it at the colon
/usr/bin/perl Configure mingw64 shared no-tests no-docs no-apps no-module no-engine
"$MAKE" -j"$JOBS" build_generated > build.log 2>&1 || { tail -n 40 build.log; exit 1; }
"$MAKE" -j"$JOBS" libcrypto-3-x64.dll >> build.log 2>&1 || { tail -n 40 build.log; exit 1; }
strip libcrypto-3-x64.dll
cp libcrypto-3-x64.dll "$WORK/out/"
cp LICENSE.txt "$WORK/out/openssl.txt"

echo "== SQLCipher $SQLCIPHER"
cd "$WORK/sqlcipher-$SQLCIPHER"
CC=gcc ./configure --with-tempstore=yes > build.log 2>&1 || { tail -n 40 build.log; exit 1; }
"$MAKE" sqlite3.c >> build.log 2>&1 || { tail -n 40 build.log; exit 1; }
# The same features of the DLL used until 1.0.0-alpha.1.
gcc -shared -O2 -o "$WORK/out/sqlcipher.dll" sqlite3.c \
  "-DSQLITE_API=__declspec(dllexport)" -DNDEBUG -DSQLITE_THREADSAFE=1 -DSQLITE_TEMP_STORE=2 \
  -DSQLITE_HAS_CODEC -DSQLCIPHER_CRYPTO_OPENSSL \
  -DSQLITE_EXTRA_INIT=sqlcipher_extra_init -DSQLITE_EXTRA_INIT_MUTEXED=sqlcipher_extra_init \
  -DSQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown \
  -DSQLITE_ENABLE_FTS3 -DSQLITE_ENABLE_FTS3_PARENTHESIS -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_RTREE \
  -DSQLITE_ENABLE_GEOPOLY -DSQLITE_ENABLE_STAT4 -DSQLITE_SOUNDEX -DSQLITE_MAX_ATTACHED=125 \
  -I"../openssl-$OPENSSL/include" "../openssl-$OPENSSL/libcrypto.dll.a" -static -s
cp LICENSE.txt "$WORK/out/sqlcipher.txt"

cd "$WORK/out"
# A DLL of the compiler exists in this computer, but not in the ones of the users.
if objdump -p ./*.dll | grep "DLL Name" | grep -iE "lib(gcc|winpthread|stdc|ssp)"; then
  echo "The DLLs depend on the compiler"; exit 1
fi
NAME="sqlcipher-$SQLCIPHER-openssl-$OPENSSL-x64.zip"
rm -f "../$NAME"
python -m zipfile -c "../$NAME" sqlcipher.dll libcrypto-3-x64.dll sqlcipher.txt openssl.txt
echo "== Put these in tools/dlls.json"
sha256sum ./* "../$NAME"
