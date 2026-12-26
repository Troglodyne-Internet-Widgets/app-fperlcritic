#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic.t - a check with the speedups against a check without them

=head1 DESCRIPTION

Every core policy of Perl::Critic checks a small source file of PPI twice in one
process: before the install and after it.  The violations must be the same.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use Perl::Critic ();
use PPI          ();

use App::fperlcritic;

my $original_find = PPI::Node->can('find');

my $violations = sub {
    my $critic = Perl::Critic->new( -profile => q{}, -severity => 1, -theme => 'core' );
    my @found;
    foreach my $violation ( $critic->critique( $INC{'PPI/Statement/Sub.pm'} ) ) {
        push @found, join "\t", $violation->policy, $violation->line_number, $violation->column_number, $violation->description;
    }
    return \@found;
};

subtest install => sub {
    my $before = $violations->();
    ok( scalar @$before, 'the check without the speedups finds violations to compare' );

    ok( App::fperlcritic::->install,              'install returns true' );
    ok( PPI::Node->can('find') != $original_find, 'install replaces the find of PPI' );

    is( $violations->(), $before, 'the check with the speedups finds the same violations' );
};

done_testing;
