package App::fperlcritic::Runner;

# ABSTRACT: Run the collectors of Perl::Critic::Distribution at the same time

use 5.014;

use strict;
use warnings FATAL => 'all';

use Cpanel::JSON::XS ();
use IO::Pipe         ();
use List::Util       ();
use MCE::Util        ();
use POSIX            ();

use Perl::Critic::Distribution ();

=head1 SYNOPSIS

    use App::fperlcritic::Runner;
    App::fperlcritic::Runner->install;

    # Each refresh of Perl::Critic::Distribution now runs its collectors in
    # child processes, at the same time.

=head1 DESCRIPTION

A refresh of L<Perl::Critic::Distribution> runs every collector that a
changed file needs, one after another.  For a file that changed in an
editor, that is one job for each collector, on the one parse of the file.
This runner forks up to one child for each CPU, gives each child every Nth
job, and reads what each job returned back from the child as JSON.  So the
refresh takes about as long as its slowest collector, in place of the sum of
them all.

The children share the parse of the file with the parent, as a fork does.
Build what the jobs share before the refresh, such as the index of
L<App::fperlcritic::Index>, so that no child builds its own.

=cut

# How many children run the jobs, at most.  Undef means one for each CPU.
# our, so that a caller or a test can set it.
our $CHILDREN;

# Set this runner for every refresh of Perl::Critic::Distribution in this
# process, when the installed version takes a runner.
# @returns Bool  true when it is set, false when Perl::Critic::Distribution takes no runner
# @example App::fperlcritic::Runner->install;
sub install {
    return 0 if !Perl::Critic::Distribution->can('runner');
    Perl::Critic::Distribution->runner( \&run );
    return 1;
}

# Run the jobs of a refresh in child processes, at the same time, and give
# back what each returned.  Fewer than two jobs, or one child, run in this
# process.
# @param   jobs  ArrayRef[CodeRef]  the jobs, each of which returns data that JSON can hold
# @returns ArrayRef  what each job returned, in the order of the jobs
# @throws  dies with the message of a job that died, or when a child gives back nothing
# @example my $results = App::fperlcritic::Runner::run( \@jobs );
sub run {
    my ($jobs) = @_;
    my $children = List::Util::min( scalar @$jobs, $CHILDREN // MCE::Util::get_ncpu() );
    if ( $children < 2 ) {
        my @results;
        foreach my $job (@$jobs) { push @results, scalar $job->() }
        return \@results;
    }

    my @running;
    foreach my $child ( 0 .. $children - 1 ) {
        my @mine = grep { $_ % $children == $child } 0 .. $#$jobs;
        my $pipe = IO::Pipe->new or die "Cannot make a pipe: $!\n";
        my $pid  = fork // die "Cannot fork: $!\n";
        if ( !$pid ) {
            $pipe->writer;
            my %got;
            my $ok = eval {
                foreach my $at (@mine) { $got{$at} = scalar $jobs->[$at]->() }
                1;
            };
            print {$pipe} Cpanel::JSON::XS->new->encode( $ok ? { results => \%got } : { error => $@ // 'a job died' } );
            $pipe->close;
            POSIX::_exit(0);
        }
        $pipe->reader;
        push @running, [ $pid, $pipe ];
    }

    my ( @results, @errors );
    foreach my $child (@running) {
        my ( $pid, $pipe ) = @$child;
        my $json = do { local $/ = undef; <$pipe> };
        $pipe->close;
        waitpid $pid, 0;
        my $got = eval { Cpanel::JSON::XS->new->decode( $json // q{} ) };
        if ( ref $got ne 'HASH' ) {
            push @errors, "A child that ran collectors gave back nothing\n";
            next;
        }
        push @errors, $got->{error} if defined $got->{error};
        my $by_job = $got->{results};
        @results[ keys %$by_job ] = values %$by_job if ref $by_job eq 'HASH';
    }
    die $errors[0] if @errors;
    $#results = $#$jobs;
    return \@results;
}

1;
