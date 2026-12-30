package App::fperlcritic;

# ABSTRACT: Check Perl with Perl::Critic, faster, and with the same results

use 5.014;

use strict;
use warnings FATAL => 'all';

use App::fperlcritic::Index  ();
use App::fperlcritic::Runner ();

=head1 SYNOPSIS

    use App::fperlcritic;
    App::fperlcritic->install;

    # Perl::Critic now runs with the speedups of this distribution.
    use Perl::Critic;
    my @violations = Perl::Critic->new( -profile => '.perlcriticrc' )->critique('lib/Foo.pm');

=head1 DESCRIPTION

A check of a large file with many policies is slow, because each policy
reads the whole document in its own way.  This distribution makes such a
check faster, with no change to Perl::Critic, to PPI or to any policy.

The rule for each speedup is that a check with it gives the violations that
a check without it gives.  A speedup that cannot keep that rule falls back to
the code that it replaces.

The speedups so far:

=over

=item L<App::fperlcritic::Index>

C<find> and C<find_first> of PPI read one flat index of each document, in
place of a walk of its tree.

=item L<App::fperlcritic::Worker>

The policies of one check run in parallel, in workers that take the next
policy from one queue.  The queue starts with the most expensive policy, by
the costs of earlier checks that L<App::fperlcritic::Cost> keeps on disk.

=item L<App::fperlcritic::Runner>

The collectors of L<Perl::Critic::Distribution> run at the same time, in
child processes, so that a refresh takes about as long as its slowest
collector.

=back

=cut

# Turn on every speedup of the distribution, for this process.  A second call
# does nothing.
# @returns Bool  true
# @example App::fperlcritic->install;
sub install {
    App::fperlcritic::Runner->install;
    return App::fperlcritic::Index->install;
}

1;
