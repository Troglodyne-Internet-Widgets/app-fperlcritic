package App::fperlcritic::Client;

# ABSTRACT: Ask fperlcritic-server for a check, without loading Perl::Critic

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Cpanel::JSON::XS ();
use Cwd              ();
use Errno            ();
use File::Spec       ();
use IO::Select       ();
use IO::Socket::UNIX ();
use Readonly         ();
use Scalar::Util     ();
use Time::HiRes      ();

=head1 SYNOPSIS

    use App::fperlcritic::Client ();

    my $client = App::fperlcritic::Client->new;
    my $reply  = $client->critique(
        file   => 'lib/Foo.pm',
        source => "package Foo;\n1;\n",
        critic => { -profile => $client->profile, -severity => 3 },
    );
    print $reply->{output};

=head1 DESCRIPTION

A client of L<App::fperlcritic::Server>, which keeps Perl::Critic loaded.
This module loads no part of Perl::Critic, so a program that uses it starts
in a few milliseconds.  Each call connects to the server, sends one request,
and reads the answer, as L<App::fperlcritic::Server/THE PROTOCOL> says.

A call dies when no server listens, when the server answers with an error,
or when the server does not answer in time.  The caller can then check in
its own process, with Perl::Critic, as L<App::fperlcritic::Command> does.

The server has its own environment and its own home directory.  So the
client finds the profile in its own, with C<profile>, and names it in each
request.  Otherwise the server finds the profile that C<PERLCRITIC> names in
the environment of the server.

=cut

# How many seconds the server has to answer a request, by default.
Readonly::Scalar my $DEFAULT_TIMEOUT => 60;

# How many bytes of an answer the client reads at a time.
Readonly::Scalar my $READ_SIZE => 65_536;

# Where the socket of the server is by default.
# @returns Maybe[Str]  F<$XDG_RUNTIME_DIR/fperlcritic.sock>, or undef when C<XDG_RUNTIME_DIR> is not set
# @example my $path = App::fperlcritic::Client->default_socket;
sub default_socket {
    my $dir = $ENV{XDG_RUNTIME_DIR} or return;
    return File::Spec->catfile( $dir, 'fperlcritic.sock' );
}

# A client of the server at a socket.
# @param   path     Maybe[Str]  the path of the socket, by default C<FPERLCRITIC_SOCKET> from the environment, or C<default_socket>
# @param   timeout  Maybe[Num]  how many seconds the server has to take a request and answer it, by default C<FPERLCRITIC_TIMEOUT> from the environment, or 60
# @returns App::fperlcritic::Client  the client
# @throws  dies when the timeout is not a number greater than 0
# @example my $client = App::fperlcritic::Client->new( path => '/bogus/fperlcritic.sock', timeout => 5 );
sub new {
    my ( $class, %opts ) = @_;
    my $path    = $opts{path}    // $ENV{FPERLCRITIC_SOCKET}  // $class->default_socket;
    my $timeout = $opts{timeout} // $ENV{FPERLCRITIC_TIMEOUT} // $DEFAULT_TIMEOUT;
    die "The timeout of fperlcritic-server must be a number of seconds greater than 0, not '$timeout'\n" if !Scalar::Util::looks_like_number($timeout) || $timeout <= 0;
    return bless { path => $path, timeout => $timeout }, $class;
}

# How many seconds the server has to take a request and answer it.
# @returns Num  the seconds
# @example my $seconds = $client->timeout;
sub timeout {
    my ($self) = @_;
    return $self->{timeout};
}

# The path of the socket that the client connects to.
# @returns Maybe[Str]  the path, or undef when there is none
# @example my $path = $client->path;
sub path {
    my ($self) = @_;
    return $self->{path};
}

# The profile that perlcritic reads in a directory, found as
# Perl::Critic::UserProfile finds it: C<PERLCRITIC> from the environment, then
# F<.perlcriticrc> in the directory, then F<.perlcriticrc> in the home
# directory.
# @param   cwd  Maybe[Str]  the directory, by default the current directory
# @returns Str  the path of the profile, or the empty string for none
# @example my $profile = $client->profile('/bogus/checkout');
sub profile {
    my ( $self, $cwd ) = @_;
    return $ENV{PERLCRITIC} if exists $ENV{PERLCRITIC};
    my $here = File::Spec->catfile( $cwd // Cwd::getcwd(), '.perlcriticrc' );
    return $here if -e $here;
    my ($home) = <~>;
    my $there = defined $home ? File::Spec->catfile( $home, '.perlcriticrc' ) : undef;
    return $there if defined $there && -e $there;
    return q{};
}

# Ask the server to check a source.
# @param   source  Str  the bytes of the source, as UTF-8
# @param   cwd     Maybe[Str]  the directory that the check runs in, by default the current directory
# @param   file    Maybe[Str]  the name of the file that the source is
# @param   critic  Maybe[HashRef]  the options for Perl::Critic->new
# @param   format  Maybe[Str]  the format of each violation in the output
# @param   several_files  Maybe[Bool]  true when the caller checks more than one file
# @returns HashRef  the answer of the server, of type result
# @throws  dies when no server listens, when the server answers with an error, or when it does not answer in time
# @example my $reply = $client->critique( source => $bytes, file => 'lib/Foo.pm' );
sub critique {
    my ( $self, %opts ) = @_;
    my $source  = delete $opts{source} // die "A source is required\n";
    my %request = ( %opts, type => 'critique', bytes => length $source, cwd => $opts{cwd} // Cwd::getcwd() );
    delete $request{$_} for grep { !defined $request{$_} } keys %request;
    return $self->_ask( \%request, $source, 'result' );
}

# Ask the server which files perlcritic checks for some paths.
# @param   paths  ArrayRef[Str]  files and directories, relative to the directory
# @param   cwd    Maybe[Str]  the directory, by default the current directory
# @returns ArrayRef[Str]  each path that is not a directory, and the Perl files under each directory
# @throws  dies when no server listens, when the server answers with an error, or when it does not answer in time
# @example my $files = $client->perl_files( paths => [ 'lib', 'bin/foo' ] );
sub perl_files {
    my ( $self, %opts ) = @_;
    my $reply = $self->_ask( { type => 'files', cwd => $opts{cwd} // Cwd::getcwd(), paths => $opts{paths} }, q{}, 'files' );
    return $reply->{files};
}

# Send one request and read its answer.  A child of the server can exit after
# it accepts the connection and before it reads, when its parent stops it as
# a spare, so a request that gets no answer is sent once more.
sub _ask {
    my ( $self, $request, $source, $type ) = @_;
    my $path = $self->path // die "No socket for fperlcritic-server: XDG_RUNTIME_DIR is not set\n";
    local $SIG{PIPE} = 'IGNORE';
    my $json  = Cpanel::JSON::XS->new->canonical;
    my $bytes = $json->encode($request) . "\n" . $source;
    my $line  = $self->_answer($bytes) // $self->_answer($bytes) // die "fperlcritic-server at $path closed with no answer\n";
    my $reply = $json->decode($line);
    die "fperlcritic-server at $path did not answer with an object\n"                                         if ref $reply ne 'HASH';
    die "fperlcritic-server at $path answered with an error: " . ( $reply->{message} // 'no message' ) . "\n" if ( $reply->{type} // q{} ) ne $type;
    return $reply;
}

# The line that the server answers a request with, or undef when the server
# closes first.  The client keeps its side of the connection open for
# writing, because the server cancels a check at the end of the input from
# the client.
sub _answer {
    my ( $self, $bytes ) = @_;
    my $sock = IO::Socket::UNIX->new( Peer => $self->path ) or die "No fperlcritic-server listens on " . $self->path . ": $!\n";
    return $self->_exchange( $sock, $bytes );
}

# Send the bytes of a request on a socket, and read the line of the answer,
# or undef when the server closes first.  One deadline covers the whole
# exchange, because a server can accept a connection and never answer.  The
# client then dies, and the socket closes, which cancels the check.
sub _exchange {
    my ( $self, $sock, $bytes ) = @_;
    my $late     = "fperlcritic-server at " . $self->path . " did not answer within " . $self->timeout . " seconds\n";
    my $deadline = Time::HiRes::time() + $self->timeout;
    my $left     = sub {
        my $seconds = $deadline - Time::HiRes::time();
        die $late if $seconds <= 0;
        return $seconds;
    };

    # A blocking syswrite waits until it sent every byte, past any deadline.
    $sock->blocking(0);
    my $select = IO::Select->new($sock);
    while ( $bytes ne q{} ) {
        $select->can_write( $left->() ) or die $late;
        my $sent = $sock->syswrite($bytes);
        next   if !defined $sent && $! == Errno::EAGAIN();
        return if !$sent;
        substr $bytes, 0, $sent, q{};
    }
    my $answer = q{};
    my $newline;
    while ( ( $newline = index $answer, "\n" ) < 0 ) {
        $select->can_read( $left->() ) or die $late;
        my $got = $sock->sysread( $answer, $READ_SIZE, length $answer );
        next   if !defined $got && $! == Errno::EAGAIN();
        return if !$got;
    }
    return substr $answer, 0, $newline + 1;
}

1;
