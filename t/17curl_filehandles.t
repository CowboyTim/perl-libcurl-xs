use strict;
use warnings;
use Test::More;

use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/../blib/arch", "$FindBin::Bin/../blib/lib";
use IO::Socket::INET;
use File::Temp qw(tempdir);

use_ok('utils::curl');

# a local HTTP server: answers every request with a fixed body
my $body = "hello from the test server\n" x 10;
my $srv = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 5, ReuseAddr => 1, Proto => 'tcp'
) or die "listen: $!\n";
my $port = $srv->sockport;
my $pid = fork();
die "fork: $!\n" unless defined $pid;
if(!$pid){
    alarm(30); # never outlive a parent that crashed
    while(my $c = $srv->accept){
        my $req = '';
        while(my $l = <$c>){
            $req .= $l;
            last if $l =~ /^\r?\n$/;
        }
        my ($len) = $req =~ /^Content-Length:\s*(\d+)/mi;
        read($c, my $in, $len) if $len;
        print $c "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: ".length($body)."\r\nConnection: close\r\n\r\n$body";
        close($c);
    }
    exit 0;
}
close($srv);
END { local $?; kill 'TERM', $pid if $pid; waitpid($pid, 0) if $pid }

my $url = "http://127.0.0.1:$port/";
my $dir = tempdir(CLEANUP => 1);
sub slurp { open(my $fh, '<', $_[0]) or return; local $/; return scalar <$fh> }

# WRITEDATA, HEADERDATA and STDERR to files opened for writing
{
    my $e = http::curl_easy_init();
    open(my $wfh, '>', "$dir/body") or die;
    open(my $hfh, '>', "$dir/header") or die;
    open(my $efh, '>', "$dir/stderr") or die;
    is(http::curl_easy_setopt($e, http::CURLOPT_URL(), $url), http::CURLE_OK(), 'URL');
    is(http::curl_easy_setopt($e, http::CURLOPT_WRITEDATA(), $wfh), http::CURLE_OK(), 'WRITEDATA to a file');
    is(http::curl_easy_setopt($e, http::CURLOPT_HEADERDATA(), $hfh), http::CURLE_OK(), 'HEADERDATA to a file');
    is(http::curl_easy_setopt($e, http::CURLOPT_STDERR(), $efh), http::CURLE_OK(), 'STDERR to a file');
    is(http::curl_easy_setopt($e, http::CURLOPT_VERBOSE(), 1), http::CURLE_OK(), 'VERBOSE');
    is(http::curl_easy_perform($e), http::CURLE_OK(), 'perform');
    undef $e;
    close($_) for $wfh, $hfh, $efh;
    is(slurp("$dir/body"), $body, 'the body is in the WRITEDATA file');
    like(slurp("$dir/header"), qr{^HTTP/1\.[01] 200 OK}, 'the header is in the HEADERDATA file');
    like(slurp("$dir/stderr"), qr{GET / HTTP}, 'the verbose output is in the STDERR file');
}

# the FILE (and its dup of the fd) of a handle is closed when the handle goes
SKIP: {
    skip "no /proc/self/fd", 1 unless -d "/proc/self/fd";
    sub fds { my @f = glob("/proc/self/fd/*"); return scalar @f }
    open(my $fh, '>', "$dir/many") or die;
    my $n = fds();
    for (1..20){
        my $e = http::curl_easy_init();
        http::curl_easy_setopt($e, http::CURLOPT_WRITEDATA(), $fh);
        http::curl_easy_setopt($e, http::CURLOPT_HEADERDATA(), $fh);
        http::curl_easy_setopt($e, http::CURLOPT_STDERR(), $fh);
        my $d = http::curl_easy_duphandle($e);
        http::curl_easy_reset($d);
    }
    is(fds(), $n, 'no file descriptors left open by gone handles');
}

# duphandle of a handle with a WRITEDATA file: both write to it
{
    my $e = http::curl_easy_init();
    open(my $wfh, '>', "$dir/dup") or die;
    http::curl_easy_setopt($e, http::CURLOPT_URL(), $url);
    http::curl_easy_setopt($e, http::CURLOPT_WRITEDATA(), $wfh);
    my $d = http::curl_easy_duphandle($e);
    is(ref($d), 'http::curl::easy', 'duphandle');
    is(http::curl_easy_perform($d), http::CURLE_OK(), 'perform on the duplicate');
    undef $d;
    is(http::curl_easy_perform($e), http::CURLE_OK(), 'perform on the original after the duplicate is gone');
    undef $e;
    close($wfh);
    is(slurp("$dir/dup"), $body x 2, 'both bodies are in the file');
}

# duphandle of a handle with a READDATA file (an upload)
{
    open(my $u, '>', "$dir/up") or die;
    print $u "upload data\n";
    close($u);
    my $e = http::curl_easy_init();
    open(my $rfh, '<', "$dir/up") or die;
    my $got = '';
    http::curl_easy_setopt($e, http::CURLOPT_URL(), $url);
    http::curl_easy_setopt($e, http::CURLOPT_UPLOAD(), 1);
    http::curl_easy_setopt($e, http::CURLOPT_INFILESIZE(), 12);
    http::curl_easy_setopt($e, http::CURLOPT_READDATA(), $rfh);
    http::curl_easy_setopt($e, http::CURLOPT_WRITEFUNCTION(), sub { $got .= $_[1]; length $_[1] });
    my $d = http::curl_easy_duphandle($e);
    is(http::curl_easy_perform($d), http::CURLE_OK(), 'upload from a READDATA file on the duplicate');
    is($got, $body, 'the body through the write callback');
}

# curl_easy_reset keeps the handle usable, callbacks set after it work
{
    my $e = http::curl_easy_init();
    open(my $wfh, '>', "$dir/reset") or die;
    http::curl_easy_setopt($e, http::CURLOPT_URL(), $url);
    http::curl_easy_setopt($e, http::CURLOPT_WRITEDATA(), $wfh);
    is(http::curl_easy_perform($e), http::CURLE_OK(), 'perform before reset');
    http::curl_easy_reset($e);
    my $got = '';
    is(http::curl_easy_setopt($e, http::CURLOPT_URL(), $url), http::CURLE_OK(), 'URL after reset');
    is(http::curl_easy_setopt($e, http::CURLOPT_WRITEFUNCTION(), sub { $got .= $_[1]; length $_[1] }),
        http::CURLE_OK(), 'WRITEFUNCTION after reset');
    is(http::curl_easy_perform($e), http::CURLE_OK(), 'perform after reset');
    is($got, $body, 'the body through the callback after reset');
    undef $e;
    close($wfh);
    is(slurp("$dir/reset"), $body, 'the file got only the body from before the reset');
}

# a multi handle: the handles stay added until removed, its cleanup releases them
{
    use Scalar::Util qw(weaken);
    my $m = http::curl_multi_init();
    my @got;
    my @e = map {
        my $i = $_;
        my $e = http::curl_easy_init();
        http::curl_easy_setopt($e, http::CURLOPT_URL(), $url);
        http::curl_easy_setopt($e, http::CURLOPT_WRITEFUNCTION(), sub { $got[$i] .= $_[1]; length $_[1] });
        is(http::curl_multi_add_handle($m, $e), http::CURLM_OK(), "multi: add handle $i");
        $e
    } 0..2;
    is_deeply(http::curl_multi_get_handles($m), \@e, 'multi: the handles in the order added');
    http::curl_multi_perform($m, my $running);
    while($running){
        http::curl_multi_poll($m, undef, 1000, my $n);
        http::curl_multi_perform($m, $running);
    }
    is_deeply(\@got, [$body, $body, $body], 'multi: three bodies');
    is(http::curl_easy_cleanup($e[1]), undef, 'multi: an easy handle cleaned up while added');
    is_deeply(http::curl_multi_get_handles($m), [$e[0], $e[2]], 'multi: it left the multi handle');
    my @w = @e;
    weaken($_) for @w;
    @e = ();
    ok(defined $w[0] && defined $w[2], 'multi: the multi handle keeps the added ones');
    is(http::curl_multi_cleanup($m), http::CURLM_OK(), 'multi: cleanup');
    ok(!defined $w[0] && !defined $w[2], 'multi: the cleanup released them');
}

done_testing();
