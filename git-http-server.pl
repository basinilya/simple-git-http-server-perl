use strict;
use warnings;
use Cwd qw(abs_path);
use File::Temp qw(tempfile);
use HTTP::Daemon;
use HTTP::Response;
use URI::Escape qw(uri_unescape);

my ($root, $port) = @ARGV;
die "Usage: perl git-http-server.pl <repository-root> [port]\n" unless defined $root && @ARGV <= 2;
$port = 8085 unless defined $port;
die "Port must be between 1 and 65535\n" unless $port =~ /^\d+$/ && $port >= 1 && $port <= 65535;
$root = abs_path($root);
die "Repository root must be an existing directory\n" unless defined $root && -d $root;

open my $path_converter, '-|', 'cygpath', '-m', $root or die "Cannot run cygpath: $!\n";
my $git_root = <$path_converter>;
close $path_converter or die "Cannot convert repository root\n";
chomp $git_root;

my $server = HTTP::Daemon->new(LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1)
    or die "Cannot listen on 127.0.0.1:$port: $!\n";
$| = 1;
print "Serving $root at http://127.0.0.1:$port/\n";

while (my $client = $server->accept) {
    while (my $request = $client->get_request) {
        my $path = uri_unescape($request->uri->path);
        if ($path !~ m{\A/[^/\\\x00-\x1f<>:"|?*]+\.git/(?:info/refs|git-upload-pack|git-receive-pack)\z}) {
            $client->send_error(404);
            last;
        }
        if ($request->method ne 'GET' && $request->method ne 'POST') {
            $client->send_error(405);
            last;
        }

        my ($input, $input_name) = tempfile(UNLINK => 1);
        my ($output, $output_name) = tempfile(UNLINK => 1);
        binmode $input;
        binmode $output;
        print {$input} $request->content or die "Cannot write CGI input: $!\n";
        seek $input, 0, 0 or die "Cannot rewind CGI input: $!\n";

        my $result;
        {
            local %ENV = %ENV;
            delete @ENV{qw(GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_NAMESPACE)};
            $ENV{MSYS2_ENV_CONV_EXCL} = join ';', grep { length } ($ENV{MSYS2_ENV_CONV_EXCL} // '', 'PATH_INFO');
            $ENV{GIT_PROJECT_ROOT} = $git_root;
            $ENV{GIT_HTTP_EXPORT_ALL} = '1';
            $ENV{REQUEST_METHOD} = $request->method;
            $ENV{PATH_INFO} = $path;
            $ENV{QUERY_STRING} = $request->uri->query // '';
            $ENV{CONTENT_TYPE} = $request->header('Content-Type') // '';
            $ENV{CONTENT_LENGTH} = length($request->content);
            $ENV{HTTP_CONTENT_ENCODING} = $request->header('Content-Encoding') // '';
            $ENV{HTTP_GIT_PROTOCOL} = $request->header('Git-Protocol') // '';
            $ENV{REMOTE_ADDR} = '127.0.0.1';
            open my $saved_stdin, '<&', \*STDIN or die "Cannot save standard input: $!\n";
            open my $saved_stdout, '>&', \*STDOUT or die "Cannot save standard output: $!\n";
            open STDIN, '<&', $input or die "Cannot redirect CGI input: $!\n";
            open STDOUT, '>&', $output or die "Cannot redirect CGI output: $!\n";
            binmode STDIN;
            binmode STDOUT;
            $result = system('git', 'http-backend');
            open STDIN, '<&', $saved_stdin or die "Cannot restore standard input: $!\n";
            open STDOUT, '>&', $saved_stdout or die "Cannot restore standard output: $!\n";
        }

        seek $output, 0, 0 or die "Cannot rewind CGI output: $!\n";
        local $/;
        my $cgi_output = <$output> // '';
        if ($result != 0 || $cgi_output !~ s/\A(.*?)\r?\n\r?\n//s) {
            warn "git http-backend failed for $path\n";
            $client->send_error(500);
            last;
        }
        my $headers = $1;
        my $response = HTTP::Response->new(200);
        for my $line (split /\r?\n/, $headers) {
            next unless $line =~ /^([^:]+):\s*(.*)$/;
            if (lc($1) eq 'status') {
                $response->code($2 =~ /^(\d{3})/ ? $1 : 500);
            }
            else {
                $response->push_header($1 => $2);
            }
        }
        $response->header(Connection => 'close');
        $response->content($cgi_output);
        $client->send_response($response);
        last;
    }
    $client->close;
}