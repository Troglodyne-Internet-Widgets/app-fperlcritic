#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic-Runner.t - the collector jobs of a refresh, run in children

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use List::Util                 ();
use POSIX                      ();
use Perl::Critic::Distribution ();
use Test::MockModule           ();

use App::fperlcritic::Runner;

# Jobs that note each run in this process, so that a run in a child leaves
# no note.
my @ran;
my @jobs = map {
    my $at = $_;
    sub { push @ran, $at; return $at == 3 ? undef : { at => $at, pid => $$ } }
} 0 .. 4;

subtest run => sub {
    local $App::fperlcritic::Runner::CHILDREN = 3;
    @ran = ();
    my $results = App::fperlcritic::Runner::run( \@jobs );

    is( scalar @$results,                     5,                     'a result for each job' );
    is( [ map { $_ && $_->{at} } @$results ], [ 0, 1, 2, undef, 4 ], 'in the order of the jobs, with undef where a job returned it' );
    is( \@ran,                                [],                    'and every job ran in a child' );
    ok( ( List::Util::none { $_ && $_->{pid} == $$ } @$results ), 'not in this process' );
    my %children = map { $_->{pid} => 1 } grep { defined } @$results;
    is( scalar keys %children, 3, 'in as many children as are allowed, at most' );

    local $App::fperlcritic::Runner::CHILDREN = 1;
    @ran = ();
    is( [ map { $_ && $_->{at} } @{ App::fperlcritic::Runner::run( \@jobs ) } ], [ 0, 1, 2, undef, 4 ], 'one child allowed runs the jobs here, and gives the same' );
    is( \@ran,                                                                   [ 0 .. 4 ],            'in this process, in order' );

    local $App::fperlcritic::Runner::CHILDREN = 3;
    @ran = ();
    App::fperlcritic::Runner::run( [ $jobs[0] ] );
    is( \@ran, [0], 'and so does one job' );

    like(
        dies {
            App::fperlcritic::Runner::run( [ @jobs[ 0, 1 ], sub { die "the collector broke\n" } ] )
        },
        qr/the[ ]collector[ ]broke/xs,
        'run dies with the message of a job that died'
    );
    like(
        dies {
            App::fperlcritic::Runner::run( [ $jobs[0], sub { POSIX::_exit(0) } ] )
        },
        qr/gave[ ]back[ ]nothing/xs,
        'and when a child gives back nothing'
    );
};

subtest install => sub {
    my $installed_runner = Perl::Critic::Distribution->can('runner');
    my $runner;
    my $distribution = Test::MockModule->new('Perl::Critic::Distribution');
    my $mock         = $installed_runner ? 'redefine' : 'define';
    $distribution->$mock( runner => sub { $runner = $_[1]; return $runner } );
    ok( App::fperlcritic::Runner->install, 'install returns true when Perl::Critic::Distribution takes a runner' );
    is( $runner, \&App::fperlcritic::Runner::run, 'and sets this runner' );
    $distribution->unmock('runner');

    # Only a version before 0.008 takes no runner.
    if ( !$installed_runner ) {
        ok( !App::fperlcritic::Runner->install, 'and false when Perl::Critic::Distribution takes none' );
    }
};

done_testing;
