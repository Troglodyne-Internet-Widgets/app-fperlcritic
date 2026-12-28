package App::fperlcritic::Queue;

# ABSTRACT: Run jobs in the workers of MCE, and die when one of them fails

use 5.014;

use strict;
use warnings FATAL => 'all';

use App::fperlcritic::Isolated ();    # loads MCE, and keeps the signal handlers of this process

=head1 SYNOPSIS

    use App::fperlcritic::Queue;

    my ($results) = App::fperlcritic::Queue::run(
        jobs    => [ sub { 1 }, sub { 2 } ],
        workers => 2,
        nothing => "A job gave back nothing\n",
    );

=head1 DESCRIPTION

L<App::fperlcritic::Worker> and L<App::fperlcritic::Runner> run their jobs
from one queue of L<MCE>: each worker takes the next job when it is free.
MCE runs in a process group of its own, as L<App::fperlcritic::Isolated> says.

A job that dies in a worker of MCE only prints its message, and the run goes
on without its result.  So C<run> takes the message back to the calling
process and dies with it.  The message is a string, also when the job died
with an object, because an object can hold data that does not cross from one
process to another.

C<run> also dies when a job gives back nothing, as when its worker ends with
C<exit> or a signal that MCE reports, such as SIGSEGV.  MCE 1.904 does not
notice a worker that ends with C<POSIX::_exit> or SIGKILL, so C<run> then
waits forever.

=cut

# Run the jobs in the workers of MCE.
# @param   jobs     ArrayRef[CodeRef]  the jobs, taken in this order, each called in scalar context
# @param   workers  Int  how many workers
# @param   nothing  Str  what to die with when a job gives back nothing
# @param   at_end   Maybe[CodeRef]  called in each worker after its last job
# @returns List  an ArrayRef of what each job returned, in the order of the jobs, and an ArrayRef of what each at_end returned
# @throws  dies with the message of a job that died, or with nothing when a job gives back nothing
# @example my ( $results, $ends ) = App::fperlcritic::Queue::run( jobs => \@jobs, workers => 4, nothing => "No result\n" );
sub run {
    my (%opts) = @_;
    my ( $jobs, $at_end ) = @opts{qw(jobs at_end)};

    my ( $results, $returned, $errors, $ends ) = App::fperlcritic::Isolated::run(
        sub {
            my ( @results, %returned, @errors, @ends );
            MCE->new(
                max_workers => $opts{workers},
                chunk_size  => 1,
                input_data  => [ 0 .. $#$jobs ],
                posix_exit  => 1,
                user_func   => sub {
                    my ( undef, $chunk ) = @_;
                    my $at = $chunk->[0];
                    my $result;
                    my $ok = eval { $result = $jobs->[$at]->(); 1 };
                    MCE->gather( $ok ? ( result => $at, $result ) : ( error => $at, "$@" ) );
                },
                user_end => sub { MCE->gather( end => undef, $at_end->() ) if $at_end },
                gather   => sub {
                    my ( $kind, $at, @values ) = @_;
                    if ( $kind eq 'end' ) { push @ends, @values; return }
                    $returned{$at} = 1;
                    if ( $kind eq 'error' ) { push @errors, @values }
                    else                    { $results[$at] = $values[0] }
                },
            )->run;
            return ( \@results, \%returned, \@errors, \@ends );
        }
    );
    die $errors->[0]   if @$errors;
    die $opts{nothing} if keys %$returned != @$jobs;
    $#$results = $#$jobs;
    return ( $results, $ends );
}

1;
