#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Queue.t - the queue that the worker and the runner share

=head1 DESCRIPTION

A job that fails in a worker of MCE only prints its message, and MCE goes on.
So these subtests check that C<run> dies when a job dies, and when a job gives
back nothing.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use List::Util  ();
use Time::HiRes ();

use App::fperlcritic::Queue;

my $nothing = "A job gave back nothing\n";

subtest 'what the jobs return' => sub {

    # Each takes long enough that one worker cannot take them all, and the
    # first takes the longest, so that it returns after the others.
    my @jobs = map {
        my $at = $_;
        sub { Time::HiRes::sleep( $at ? 0.05 : 0.2 ); return $at == 3 ? undef : { at => $at, pid => $$ } }
    } 0 .. 4;
    my ( $results, $ends ) = App::fperlcritic::Queue::run( jobs => \@jobs, workers => 3, nothing => $nothing, at_end => sub { return ( $$, 'end' ) } );

    is( [ map { $_ && $_->{at} } @$results ], [ 0, 1, 2, undef, 4 ], 'the results have the order of the jobs, with undef where a job returned it' );
    ok( ( List::Util::none { $_ && $_->{pid} == $$ } @$results ), 'no job ran in this process' );
    is( scalar( grep { $_ eq 'end' } @$ends ), 3, 'at_end ran once in each worker, and returned a list' );

    ( $results, $ends ) = App::fperlcritic::Queue::run( jobs => [ sub { 1 }, sub { return } ], workers => 2, nothing => $nothing );
    is( $results, [ 1, undef ], 'a last job that returns nothing still has its place' );
    is( $ends,    [],           'and no at_end gives no ends' );
};

subtest 'a job that fails' => sub {
    my $run = sub {
        my ($job) = @_;
        return dies {
            App::fperlcritic::Queue::run( jobs => [ sub { 1 }, $job, sub { 3 } ], workers => 2, nothing => $nothing )
        };
    };
    is( $run->( sub { die "broken\n" } ), "broken\n", 'run dies with the message of the job' );

    # An object that holds code does not cross from one process to another.
    my $error = $run->(
        sub {
            die bless( { code => sub { } }, 'Fake::Exception' );
        }
    );
    ok( !ref $error, 'an object that a job died with arrives as a string' );
    like( $error, qr/\AFake::Exception=HASH/xs, 'which is what the object gives as a string' );

    is( $run->( sub { exit 0 } ), $nothing, 'and run dies when the worker of a job exits' );
};

done_testing;
