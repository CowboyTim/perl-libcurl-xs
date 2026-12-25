use ExtUtils::MakeMaker;

use strict;

# where libcurl is: LIBCURL_INC (the dir holding curl/curl.h), LIBCURL_LIB and
# LIBCURL_RPATH; else pkg-config; else the compiler's usual include dirs
# (Debian: /usr/include/<multiarch>, Alpine: /usr/include), where the
# library is in the linker's default path and needs no -L or rpath
sub pkg_config {
    my ($what) = @_;
    my $r = `pkg-config libcurl $what 2>/dev/null` // '';
    chomp $r;
    return (split ' ', $r)[0] // '';
}

my $inc_given = $ENV{LIBCURL_INC};
$ENV{LIBCURL_INC} ||= do {
    my $inc = pkg_config('--cflags-only-I') =~ s/^-I//r;
    if(!$inc){
        my $multiarch = `cc -print-multiarch 2>/dev/null` // '';
        chomp $multiarch;
        ($inc) = grep {-e "$_/curl/curl.h"}
            ($multiarch ? "/usr/include/$multiarch" : ()), '/usr/include', '/usr/local/include';
    }
    die "No libcurl found: no curl/curl.h (install the libcurl dev package or set LIBCURL_INC)\n"
        unless $inc and -e "$inc/curl/curl.h";
    $inc;
};
# a given <prefix>/include: the library is in <prefix>/lib
$ENV{LIBCURL_LIB} //= $inc_given ? $inc_given =~ s/\/include/\/lib/r : pkg_config('--libs-only-L') =~ s/^-L//r;
$ENV{LIBCURL_RPATH} //= $ENV{LIBCURL_LIB};

print "LIBCURL_INC: $ENV{LIBCURL_INC}\n";
print "LIBCURL_LIB: $ENV{LIBCURL_LIB}\n";
print "LIBCURL_RPATH: $ENV{LIBCURL_RPATH}\n";

my $l_dir = $ENV{LIBCURL_LIB}   ? "-L$ENV{LIBCURL_LIB}" : "";
my $r_dir = $ENV{LIBCURL_RPATH} ? "-Wl,-R$ENV{LIBCURL_RPATH} -Wl,-rpath=$ENV{LIBCURL_RPATH}" : "";

{
    local @ARGV = ();
    do './curl_constants.PL'
        or die "problem running curl_constants.PL: exit:$?, $@\n";
}

use Config;

WriteMakefile(
    NAME                => 'utils::curl',
    VERSION_FROM        => 'lib/utils/curl.pm',
    LIBS                => ["$l_dir -lcurl"],
    CCFLAGS             => "$Config{ccflags} -Wextra -Werror -fPIC -rdynamic",
    LDDLFLAGS           => "-shared -Wl,--disable-new-dtags $l_dir $r_dir -lcurl",
    OPTIMIZE            => '-Os',
    MAN1PODS            => {},
    MAN3PODS            => {},
    DEFINE              => '-UXS_APIVERSION_BOOTCHECK -UXS_VERSION_BOOTCHECK',
    INC                 => "-I. -I$ENV{LIBCURL_INC}",
    NO_META             => 1,
    PL_FILES            => {},
    NO_MYMETA           => 1,
    NO_PERLLOCAL        => 1,
    NO_PACKLIST         => 1,
    NEEDS_LINKING       => 1,
    XSMULTI             => 1,
    BUILD_REQUIRES      => {"ExtUtils::MakeMaker" => '7.12'},
    XS                  => {
        'lib/utils/curl.xs'       => 'lib/utils/curl.c',
    },
);
