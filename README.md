# NAME

App::fperlcritic - Check Perl with Perl::Critic, faster, and with the same results

# VERSION

version 0.006

# SYNOPSIS

```perl
use App::fperlcritic;
App::fperlcritic->install;

# Perl::Critic now runs with the speedups of this distribution.
use Perl::Critic;
my @violations = Perl::Critic->new( -profile => '.perlcriticrc' )->critique('lib/Foo.pm');
```

# DESCRIPTION

A check of a large file with many policies is slow, because each policy
reads the whole document in its own way.  This distribution makes such a
check faster, with no change to Perl::Critic, to PPI or to any policy.

The rule for each speedup is that a check with it gives the violations that
a check without it gives.  A speedup that cannot keep that rule falls back to
the code that it replaces.

The speedups so far:

- [App::fperlcritic::Index](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3AIndex)

    `find` and `find_first` of PPI read one flat index of each document, in
    place of a walk of its tree.

- [App::fperlcritic::Worker](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3AWorker)

    The policies of one check run in parallel, in workers that take the next
    policy from one queue.  The queue starts with the most expensive policy, by
    the costs of earlier checks that [App::fperlcritic::Cost](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3ACost) keeps on disk.

- [App::fperlcritic::Runner](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3ARunner)

    The collectors of [Perl::Critic::Distribution](https://metacpan.org/pod/Perl%3A%3ACritic%3A%3ADistribution) run at the same time, in
    child processes, so that a refresh takes about as long as its slowest
    collector.

- [App::fperlcritic::Server](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3AServer)

    `fperlcritic-server` keeps Perl::Critic and the policies of each profile
    loaded, and answers each check from a child that it forked before the check
    came.  So a check pays for no new process and no load of the policies.

- [App::fperlcritic::Command](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3ACommand)

    `fperlcritic` takes the command line of `perlcritic` and prints its
    report.  It asks `fperlcritic-server` through [App::fperlcritic::Client](https://metacpan.org/pod/App%3A%3Afperlcritic%3A%3AClient),
    which loads no part of Perl::Critic.  When the server cannot answer, it
    checks in its own process with the speedups above.

# METHODS

## install

Turn on every speedup of the distribution, for this process.  A second call does nothing.

Returns Bool, true.

```
App::fperlcritic->install;
```

## stamp(path)

The inode, the modification time and the size of a file, which change when the file is written or replaced.

- path

    Str - the file

Returns Maybe\[Str\], the three, or undef when the file is not there.

```perl
my $stamp = App::fperlcritic::stamp('lib/Foo.pm');
```

# BUGS

Please report any bugs or feature requests on the bugtracker website
[https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues](https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues)

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

# AUTHORS

Current Maintainers:

- George S. Baugh <george@troglodyne.net>

# CONTRIBUTOR

troglodyne-robot <trogbot@troglodyne.net>

# COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
