# Regression tests for `num.c`

These CNFs check the big number code in `num.c` that is used when Dualiza
is built without GMP (the default of `./configure.sh`).  Each CNF triggers
one of the four lost carry or borrow bugs fixed in commit `fbef49e`
("Fix lost carries and borrows in non-GMP number code", pull request #1).
With the old `num.c` they give a wrong model count, with the fixed one the
exact count.

Run them with

```
cnfs/num/test.sh
```

which is also called by the top-level `./test.sh`.

## Notation

Without GMP a number is a vector of 32-bit words, least significant word
first.  For example, `[0x0, 0x2]` is 2·2^32 = 2^33.

## Why a separate directory

The bugs only show up if a carry or borrow has to cross the boundary from
word 0 to word 1, i.e. the numbers involved are at least 2^32.  So every
CNF here has a model count above 2^32.

The harness in `cnfs/test.sh` runs each CNF in all configurations of
`formulas/common.sh`, among them 6 with the primal engine (`--no-dual`)
for counting and the same 6 again with `-e`.  The primal engine counts
every model on its own (one partial model per model), while the dual
engine (the default) needs only a few partial models.  Measured on a
single clause `(1 ∨ 2)` with `n` variables:

| `n` | count | partial models `--no-dual` | time `--no-dual` | partial models default |
|---|---|---|---|---|
| 16 | 49152 | 49152 | 0.01 s | |
| 20 | 786432 | 786432 | 0.05 s | |
| 24 | 12582912 | 12582912 | 0.65 s | 2 |

A CNF with more than 2^32 models therefore needs more than 2^32 iterations
of the primal engine.  Extrapolated from `n = 24`, this is roughly 4
minutes per run, and `cnfs/test.sh` would do 12 such runs per file.
Measured: each of the four CNFs here was still running after 30 s with
`--no-dual`.

In addition, the two `sub_number` bugs are only reachable with
`--discountmax=1000`.  `sub_number` is only called by `discount ()`,
which only runs if the discount is at most `--discountmax` (default 0).
`cnfs/test.sh` never sets this option.

So `cnfs/test.sh` would be both too slow for these files and unable to
catch two of the four bugs.  The `test.sh` here skips the primal engine
and checks each CNF against its exact model count, which is stored in the
CNF itself:

```
c count 15032385536
c options --discountmax=1000 --no-elim
p cnf 38 8
...
```

Every file is run with the default configuration, the BDD engine (`-b`)
and the options from its `c options` line.  All runs together take about
0.04 s.  The exact counts were verified by brute-force enumeration over
the variables that occur in the clauses (times 2 for every free variable).

The CNFs were found by random testing (small random CNFs with many free
variables) and then minimized.  Each file is chosen such that with its
options only the build with the corresponding fix reverted gives a wrong
count (see the table at the end).

## The four fixes

### 1. `add_power_of_two_to_number` (`1012.cnf`)

The loop stopped as soon as the updated word was non-zero, so it only
carried into the next word if the word wrapped around to exactly zero.
That is fine for adding 1, but when adding `2^bit` with `bit > 0`, an
overflow can leave a non-zero word, and then 2^32 is silently lost.

```c
// before
unsigned after = before + inc;
n[0].start[word] = after;
if (after)          // non-zero: stop, no carry
  break;
inc = 1, word++;    // only reached if after == 0

// after
unsigned after = before + inc;
n[0].start[word] = after;
if (after >= before) // no overflow: stop
  break;
inc = 1, word++;     // overflow: carry into the next word
```

Example on numbers: (2^31 + 16) + 2^31, i.e. `[0x80000010]` plus `2^31`
(`bit = 31`, word 0).

- **Before:** word 0 becomes `0x80000010 + 0x80000000` = `0x00000010`.
  That is non-zero, so the loop stops and the carry is lost.  The result
  is `[0x10]` = 16.
- **After:** `0x10 < 0x80000010` detects the overflow, so 1 is carried
  into word 1.  Word 1 does not exist yet, so it is pushed as 0 and then
  incremented.  The result is `[0x10, 0x1]` = 4294967312.

CNF `1012.cnf` (default options):

```
p cnf 33 3
2 -1 0
2 3 -4 0
-5 -2 3 0
```

The clauses use 5 variables, of which 18 out of 32 assignments are models,
and the other 28 variables are free, so the exact count is
18 · 2^28 = 4831838208.

- **Before:** `dualiza 1012.cnf` prints 536870912, which is
  the exact count minus 2^32.
- **After:** it prints 4831838208.

### 2. `add_number` (`1013.cnf`)

The loop only went over the words of `other`.  If `res` has more words
than `other`, a remaining carry was not added to `res[i]` for
`i >= other_count`.  Instead, it was pushed as a new most significant
word.

```c
// before
for (unsigned i = 0; i < other_count; i++)
  {
    carry += other[0].start[i];
    if (i < res_count)
      {
        carry += res[0].start[i];
        res[0].start[i] = (unsigned) carry;
      }
    else
      PUSH (res[0], (unsigned) carry);
    carry >>= 32;
  }
if (carry)
  PUSH (res[0], (unsigned) carry);

// after
for (unsigned i = 0; i < other_count || (carry && i < res_count); i++)
  {
    if (i < other_count)
      carry += other[0].start[i];
    if (i < res_count)
      {
        carry += res[0].start[i];
        res[0].start[i] = (unsigned) carry;
      }
    else
      PUSH (res[0], (unsigned) carry);
    carry >>= 32;
  }
if (carry)
  PUSH (res[0], (unsigned) carry);
```

Example on numbers: (2^33 − 1) + 1, i.e. `[0xffffffff, 0x1] + [0x1]`.

- **Before:** word 0 becomes `0xffffffff + 1` = `0x0` with carry 1.
  `other` has only one word, so the loop ends and the carry is pushed as a
  new word.  The result is `[0x0, 0x1, 0x1]` = 2^64 + 2^32 =
  18446744078004518912.
- **After:** word 0 is the same.  The carry is still 1, so the loop
  continues with word 1: `0x1 + 1` = `0x2`, no carry.  The result is
  `[0x0, 0x2]` = 2^33 = 8589934592.

CNF `1013.cnf` (options `-b`, i.e. the BDD engine, which adds
up the counts of BDD nodes with `add_number`):

```
p cnf 35 3
5 -6 0
10 0
-35 11 0
```

The clauses use 5 variables with 9 out of 32 assignments as models, and
30 variables are free, so the exact count is 9 · 2^30 = 9663676416.

- **Before:** `dualiza -b 1013.cnf` prints
  18446744079078260736, which is the exact count plus 2^64 − 2^32, the
  same pattern as in the example on numbers.
- **After:** it prints 9663676416.

### 3. `sub_number`, borrow value (`1014.cnf`)

The borrow was computed as `carry >> 32` from a 64-bit difference.  If the
subtraction wraps around, the difference is close to 2^64, so the borrow
was `0xffffffff` instead of 1.  With `-DNDEBUG` the final `assert` does
not catch this.  The same rewrite also fixes bug 4 below, so the code is
shown only here.

```c
// before
uint64_t carry = 0;
for (unsigned i = 0; i < other_count; i++)
  {
    carry += other[0].start[i];
    if (i < res_count)
      {
        carry = res[0].start[i] - carry;   // wraps to ~2^64 if negative
        res[0].start[i] = (unsigned) carry;
      }
    else
      assert (!carry);
    carry >>= 32;                          // 0xffffffff instead of 1
  }
assert (!carry);

// after
uint64_t borrow = 0;
for (unsigned i = 0; i < other_count || (borrow && i < res_count); i++)
  {
    const uint64_t sub = borrow + (i < other_count ? other[0].start[i] : 0);
    if (i < res_count)
      {
        const uint64_t word = res[0].start[i];
        res[0].start[i] = (unsigned) (word - sub);
        borrow = word < sub;               // 0 or 1
      }
    else
      assert (!sub);
  }
assert (!borrow);
```

Example on numbers: 2^33 − (2^32 + 1), i.e. `[0x0, 0x2] − [0x1, 0x1]`.

- **Before:** word 0 becomes `0x0 − 1` = `0xffffffff`, but the borrow is
  `0xffffffff`.  Word 1 then subtracts `0x1 + 0xffffffff` = 2^32 from
  `0x2`, which leaves the lower 32 bits at `0x2`.  The result is
  `[0xffffffff, 0x2]` = 12884901887.
- **After:** word 0 becomes `0xffffffff` with borrow 1.  Word 1 becomes
  `0x2 − (0x1 + 1)` = `0x0`, no borrow.  After normalization the result
  is `[0xffffffff]` = 4294967295.

CNF `1014.cnf` (options
`--discountmax=1000 --no-elim`; without `--no-elim` this CNF does not
reach the bug):

```
p cnf 38 8
-8 6 -4 0
4 37 0
-28 0
36 18 0
-6 -8 0
-6 -36 0
37 -6 0
-37 4 0
```

The exact count is 15032385536 = 7 · 2^31.

- **Before:** `dualiza --discountmax=1000 --no-elim
  1014.cnf` prints 19327352832, which is 2^32 too
  many.
- **After:** it prints 15032385536.

### 4. `sub_number`, borrow propagation (`1015.cnf`)

Like `add_number`, `sub_number` did not propagate the borrow beyond the
last word of `other`.  The fix is the loop condition
`i < other_count || (borrow && i < res_count)` in the code of fix 3.

Example on numbers: 2^33 − 1, i.e. `[0x0, 0x2] − [0x1]`.

- **Before:** word 0 becomes `0xffffffff`.  `other` has only one word, so
  the loop ends and word 1 is never decremented.  The result is
  `[0xffffffff, 0x2]` = 12884901887.
- **After:** word 0 becomes `0xffffffff` with borrow 1.  The loop
  continues with word 1: `0x2 − 1` = `0x1`.  The result is
  `[0xffffffff, 0x1]` = 8589934591.

CNF `1015.cnf` (options `--discountmax=1000`):

```
p cnf 39 9
15 -36 0
-37 26 0
-15 -26 0
15 -39 0
11 0
-36 37 0
12 -26 0
-12 36 0
-7 0
```

The exact count is 6442450944 = 3 · 2^31.

- **Before:** `dualiza --discountmax=1000
  1015.cnf` prints 10737418240, which is 2^32
  too many (word 1 was not decremented).
- **After:** it prints 6442450944.

This CNF also gives a wrong count if only fix 3 is reverted, because the
borrow that is not propagated here is the same borrow whose value fix 3
corrects.

## Results

The operations on numbers, measured with a small C program linked
against the object files of the old and the fixed `num.c`:

| Operation | old `num.c` | fixed `num.c` |
|---|---|---|
| `add_power_of_two_to_number`: (2^31 + 16) + 2^31 | 16 | 4294967312 |
| `add_number`: (2^33 − 1) + 1 | 18446744078004518912 | 8589934592 |
| `sub_number`: 2^33 − (2^32 + 1) | 12884901887 | 4294967295 |
| `sub_number`: 2^33 − 1 | 12884901887 | 8589934591 |

The CNFs, each with the options from its `c options` line.  "Only fix
*k* reverted" is the fixed `num.c` with just that one fix undone.  Wrong
counts are in bold.

| CNF | options | exact | old | only fix 1 reverted | only fix 2 reverted | only fix 3 reverted | only fix 4 reverted | fixed |
|---|---|---|---|---|---|---|---|---|
| `1012.cnf` | (none) | 4831838208 | **536870912** | **536870912** | 4831838208 | 4831838208 | 4831838208 | 4831838208 |
| `1013.cnf` | `-b` | 9663676416 | **18446744079078260736** | 9663676416 | **18446744079078260736** | 9663676416 | 9663676416 | 9663676416 |
| `1014.cnf` | `--discountmax=1000 --no-elim` | 15032385536 | **19327352832** | 15032385536 | 15032385536 | **23622320128** | 15032385536 | 15032385536 |
| `1015.cnf` | `--discountmax=1000` | 6442450944 | **10737418240** | 6442450944 | 6442450944 | **15032385536** | **10737418240** | 6442450944 |

`test.sh` also runs every CNF with the default options and with `-b`.
With the old `num.c` this gives wrong counts in addition to the ones
above: 5368709120 for `1013.cnf` and 6442450944 for
`1014.cnf` with the default options (both caused by
fix 1).
