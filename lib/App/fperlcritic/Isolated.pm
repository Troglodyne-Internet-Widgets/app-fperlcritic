package App::fperlcritic::Isolated;

# ABSTRACT: Run MCE in a process group of its own

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use IO::Pipe ();
use POSIX    ();

# MCE serializes with Sereal at this version when Sereal loaded before it,
# and with Storable otherwise, which cannot thaw a violation.
use Sereal::Decoder 3.015 ();
use Sereal::Encoder 3.015 ();

# The signals that MCE::Signal traps when it loads, to stop MCE.  It also sets
# SIGCHLD to its default, so that MCE can reap its workers.
my @STOPPING;

BEGIN {
    @STOPPING = qw{ABRT HUP INT PIPE QUIT TERM};
    local @SIG{ @STOPPING, 'CHLD' } = @SIG{ @STOPPING, 'CHLD' };
    require MCE;
}

=head1 SYNOPSIS

    use App::fperlcritic::Isolated;

    my @squares = App::fperlcritic::Isolated::run( sub {
        my @found;
        MCE->new(
            input_data => [ 1 .. 4 ],
            user_func  => sub { MCE->gather( $_[1][0] ** 2 ) },
            gather     => sub { push @found, @_ },
        )->run;
        return @found;
    } );

=head1 DESCRIPTION

L<MCE::Signal> traps SIGABRT, SIGHUP, SIGINT, SIGPIPE, SIGQUIT and SIGTERM
when it loads, in the whole process.  When the process that runs MCE gets one
of them, it sends SIGINT or SIGPIPE to its whole process group.  The program
that started the process is often in that group, such as an editor that runs
each check in a child, or a harness of CI.  A check that it stops at a time
limit then stops the program too.

This module loads MCE with the handlers of the process kept as they were.
C<run> then runs MCE in a child that leads a process group of its own, so
that MCE stops only the processes of that group.

If the process that calls C<run> gets one of those signals during a run, it
sends SIGTERM to the group of the run first.  Then it does with the signal
what it did before the run: it calls its own handler, or it ends of the
signal.  If its handler returns, C<run> dies, because the run is stopped.
So no worker outlives it: a worker of MCE whose manager is gone does not
exit, and waits on its socket.  A signal that it ignores stays ignored.

On Windows, MCE::Signal traps no signals, and a process cannot lead a group.
There C<run> calls the code in the process that calls it.

=cut

# Run code that runs MCE in a child that leads a process group of its own,
# and give back what the code returned.  What the code returns crosses a
# pipe with Sereal, as what the workers of MCE gather does, and what the code
# changes in its process stays in the child.
# @param   code  CodeRef  the code
# @returns List  what the code returned, in list context
# @throws  dies with the message of the code when it dies, and when the child ends with no answer
# @example my @found = App::fperlcritic::Isolated::run( sub { ...; return @found } );
sub run {
    my ($code) = @_;
    return $code->() if $^O eq 'MSWin32';

    my $pipe = IO::Pipe->new or die "Cannot make a pipe: $!\n";
    my ( $group, @forwarders );
    foreach my $signal (@STOPPING) { push @forwarders, _forwarder( \$group, $signal, $SIG{$signal} ) }
    local @SIG{@STOPPING} = @forwarders;
    my $pid = fork // die "Cannot fork: $!\n";
    if ( !$pid ) {
        $pipe->writer;
        setpgrp 0, 0;
        local @SIG{@STOPPING} = ('DEFAULT') x @STOPPING;    # a forwarded signal ends the group, whatever the handlers of the caller do
        my @results;
        my $ok = eval { @results = $code->(); 1 };
        print {$pipe} Sereal::Encoder::encode_sereal( $ok ? [ 1, \@results ] : [ 0, $@ ] );
        $pipe->close;
        POSIX::_exit(0);
    }

    $group = $pid;
    $pipe->reader;
    my $answer = do { local $/ = undef; <$pipe> };
    $pipe->close;
    waitpid $pid, 0;
    die "The process that runs MCE ended with status $? and no answer\n" if ( $answer // q{} ) eq q{};
    my ( $ok, $value ) = @{ Sereal::Decoder::decode_sereal($answer) };
    die $value if !$ok;
    return @$value;
}

# The handler of a signal in the caller of run while the group of the run
# works: it stops the group, and then does what the process did with the
# signal before, so that no worker outlives a process that the signal ends.
# An ignored signal stays ignored and stops nothing, and a handler named by a
# string gets the default action.  The group is the PID of its leader, known
# once the fork returns.
sub _forwarder {
    my ( $group, $signal, $previous ) = @_;
    return 'IGNORE' if ( $previous // q{} ) eq 'IGNORE';
    return sub {
        kill 'TERM', -$$group, $$group if defined $$group;
        return $previous->(@_) if ref $previous eq 'CODE';
        $SIG{$signal} = 'DEFAULT';    ## no critic (RequireLocalizedPunctuationVars) -- the process ends of the signal next
        kill $signal, $$;
        return;
    };
}

1;
