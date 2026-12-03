# Edge Detector Project

## Goal

This project detects edges in images using a 3x3 Laplacian filter. It uses
POSIX threads both to process separate input images concurrently and to divide
each image's rows among worker threads.

## Input and output

The program accepts one or more PPM image filenames. Each input must be a
binary PPM (`P6`) image with a maximum color value of 255. The directory
wrapper, `run_program.sh`, accepts one directory and passes its `.ppm` images
to the program.

For each input image, the program writes a binary PPM output named according
to its position in the input list: `laplacian1.ppm`, `laplacian2.ppm`, and so
on. Output files are written to the current working directory. If an output
with the same name already exists, it is overwritten. The program prints the
total elapsed time after processing all inputs; individual filter durations
are recorded internally but are not printed.

## Program structure

- `main` validates the command-line arguments, allocates per-input thread
  state, starts one `manage_image_file` thread per image, joins those threads,
  and prints the total elapsed time.
- `manage_image_file` handles one input image: it reads the image, calls
  `apply_filters`, writes the result, and releases the image buffers.
- `read_image` parses the PPM header, checks the format and dimensions, and
  reads the RGB pixel data with `fread`.
- `apply_filters` allocates the result image, divides its rows among up to
  `LAPLACIAN_THREADS` worker threads, joins them, and records the filtering
  duration.
- `compute_laplacian_threadfn` processes the rows assigned to one worker. For
  each pixel, it applies the 3x3 Laplacian kernel to the red, green, and blue
  channels, wraps coordinates at image edges, clamps the results to 0–255,
  and stores them in the result buffer.
- `wrap_filter_coordinate` calculates wrapped image coordinates for the
  convolution.
- `write_image` writes a P6 header and the result pixels using `fwrite`.
- `run_program.sh` compiles the program, collects `.ppm` files from the
  provided directory (excluding generated `laplacianN.ppm` files), and runs
  `edge_detector` on the collected inputs.

### Shared state and configuration

The mutable global `file_errors` counts errors that occur across image and
worker threads. `error_mutex` protects updates to that counter. The
`LAPLACIAN_THREADS` macro sets the maximum number of filter workers per image
(currently 8); `FILTER_WIDTH`, `FILTER_HEIGHT`, and `RGB_COMPONENT_COLOR`
define the filter dimensions and maximum channel value.

`PPMPixel` represents one RGB pixel. `struct parameter` passes a worker the
input and result buffers, image dimensions, and its assigned row range.
`struct file_name_args` passes an input filename and output filename to each
image-management thread and holds that image's measured filter duration.

## Data flow

```mermaid
flowchart TD
    U[User] -->|Direct: filenames| M[main]
    U -->|Directory| S[run_program.sh]
    S -->|Compile and collect PPM files| M

    M -->|One thread per input, in parallel| I[manage_image_file]
    I -->|Filename| R[read_image]
    R -->|Pixels, width, height| A[apply_filters]
    A -->|Disjoint row ranges| W[Worker threads, in parallel]
    W --> C[compute_laplacian_threadfn]
    C -->|Write assigned rows| B[Result image buffer]
    B -->|Workers joined before return| A
    A -->|Result pixels| I
    I --> O[write_image]
    O -->|P6 header and RGB data| F[laplacianN.ppm]

    M -->|Join image threads; report total time and status| T[Program exit]
```

## Use of concurrency

Concurrency is implemented at two levels. `main` creates one
image-management thread for each input filename, allowing different images to
be read, filtered, and written at the same time. Each image-management thread
then calls `apply_filters`, which creates up to `LAPLACIAN_THREADS` worker
threads for that image. The actual worker count is the smaller of the
configured maximum and the image height, so every worker receives at least
one row.

The worker threads divide the image by rows. `row_size` is
`image_height / thread_count`, and worker `i` starts at row `i * row_size`.
Each worker except the last receives `row_size` rows; the last receives all
remaining rows. This covers the full image with non-overlapping row ranges,
even when the height is not evenly divisible by the worker count. If creating
a worker fails, `apply_filters` computes that worker's row range
synchronously; this range is still disjoint from the rows handled by other
workers.

The program uses `pthread_join` to wait for worker threads before their result
buffer is used or freed, and to wait for image-management threads before
`main` frees the thread argument arrays or checks the final error count.
Updates to the shared `file_errors` counter are protected by `error_mutex`.
Workers only read the input pixel buffer; they write to separate rows in the
result buffer. The image manager writes the result to disk only after all
filter workers have joined. Each worker also has its own parameter entry, and
the parameter arrays and image buffers stay alive until their workers finish.

Each image-management thread uses its own `file_name_args` entry, output
filename, and elapsed-time field. Within one program run, this prevents image
threads from updating the same per-image state or writing the same output
file. However, separate program invocations in the same working directory use
the same names, such as `laplacian1.ppm`; there is no cross-process lock, so
simultaneous runs should use separate working directories. Error messages
from different threads may also appear in a different order between runs.

If `pthread_join` unexpectedly fails, the program reports the error and marks
the run as failed, but cannot guarantee that the target thread has stopped
before cleanup. During normal execution, each successfully created thread is
joined before its associated data is released.

## Experiment setup

The experiment was run on machine `cf165-22`, which has 28 CPU cores. The
worker-thread counts tested were 1, 2, 4, and 8. These doubling values provide
a one-worker baseline for the filter and show the effect of progressively increasing
parallelism; 8 was the largest count tested. For each count, set
`LAPLACIAN_THREADS` to that value and rebuild the program. The program uses
no more filter workers than the image has rows.

The same machine and terminal were used for all runs, and the experiments were
completed within about 10 minutes with the same tabs left open. This kept the
machine and interactive environment as consistent as possible between
measurements.

Experiment 1 processed `photos-1/sage_2.ppm` by itself. The same image was
used for every thread count, with three runs per count. Experiment 2 processed
all 10 PPM images in the `photos-1` directory together, also with three runs
per count. From the project directory, these workloads can be run with
`./edge_detector photos-1/sage_2.ppm` and `./run_program.sh photos-1`,
respectively. The tables report the minimum, median, and maximum total
elapsed time across the three runs, in seconds.

**Experiment 1: one image at a time (`sage_2.ppm`).**

| Worker threads | Min elapsed (s) | Median elapsed (s) | Max elapsed (s) |
| ---: | ---: | ---: | ---: |
| 1 | 0.0695 | 0.0747 | 0.0795 |
| 2 | 0.0532 | 0.0535 | 0.0541 |
| 4 | 0.0351 | 0.0368 | 0.0411 |
| 8 | 0.0338 | 0.0348 | 0.0351 |

**Experiment 2: all 10 images at a time (`photos-1`).**

| Worker threads | Min elapsed (s) | Median elapsed (s) | Max elapsed (s) |
| ---: | ---: | ---: | ---: |
| 1 | 0.2015 | 0.2030 | 0.2173 |
| 2 | 0.1858 | 0.1874 | 0.1880 |
| 4 | 0.1770 | 0.1800 | 0.1805 |
| 8 | 0.1831 | 0.1886 | 0.1916 |

## Discussion

### Results and thread-count trends

For the single-image experiment, the median elapsed time fell as the worker
count increased: from 0.0747 seconds with one worker to 0.0535 with two,
0.0368 with four, and 0.0348 with eight. Eight workers gave the lowest
observed median, about 53% below the one-worker result (approximately a
2.15x speedup). The improvement from four to eight workers was much smaller:
about 5% less elapsed time. This is a sign of diminishing returns as the
parallel portion of the work becomes a smaller share of total runtime or
thread and memory overhead becomes more significant.

The 10-image experiment improved through four workers per image, with the
median falling from 0.2030 seconds at one worker to 0.1800 at four, about an
11% reduction. At eight workers the median rose to 0.1886 seconds, about 4.8%
slower than the four-worker result, though still faster than the one-worker
setting. This is counter to the expectation that adding workers always
reduces elapsed time. A likely explanation is oversubscription: the program
already processes the 10 images concurrently, and each image can create its
own worker pool. If all pools are active, eight workers per image could mean
up to 80 filter workers competing for 28 CPU cores, in addition to the
image-management threads. Scheduling and thread-creation overhead can then
outweigh the extra parallelism. This is a plausible explanation, not proven
by the timing data alone.

The best tested count therefore depends on the workload: eight workers had
the best median for one image, while four workers per image had the best
median for all 10 images together. Eight is only the largest count tested,
not necessarily the best count for a single image on this 28-core machine.

### Performance model and core count

Amdahl's Law models the speedup available when a fraction of a task can be
parallelized. If `P` is the parallel fraction and `N` is the number of
workers, the idealized speedup is
`S(N) = 1 / ((1 - P) + P / N)`. The serial fraction limits speedup even as
the number of workers grows; real programs also pay scheduling, synchronization,
and data-movement costs [1]. The single-image results are consistent with
diminishing returns: elapsed time drops substantially through four workers,
then only slightly at eight. The 10-image results also fit the model's
warning that ideal speedup is not guaranteed, but their eight-worker slowdown
requires accounting for overhead and contention beyond the idealized formula.

The experiment held the machine constant at 28 CPU cores, so it measures the
effect of changing worker counts on one machine; it does not establish a
statistical correlation between core count and elapsed time across different
machines. More cores provide capacity for parallel work, but elapsed time
does not generally decrease in direct proportion to core count. The
parallelizable fraction, workload size, memory bandwidth, thread overhead,
and number of simultaneously processed images all matter. In particular,
the 10-image configuration creates nested parallelism: with 10 inputs and
eight filter workers per image, the program may have up to 80 filter workers
active, which exceeds the machine's 28 cores.

### Limitations and possible improvements

The reported total time is end-to-end: `main` measures image-thread creation,
file reading, filtering, file writing, and thread joins together. That is
useful for measuring user-visible runtime, but it does not isolate the
Laplacian computation. The worker threads are also created and joined for
each image, so their overhead is included. The 10-image experiment has
additional image-level concurrency, making its worker-count results different
from the single-image experiment.

Each setting was measured only three times. Using the same machine and
terminal within about 10 minutes helped keep conditions similar, but does not
control background CPU load or guarantee that runs were otherwise identical.
The short runtimes make such variation more noticeable. A stronger follow-up
would use more repetitions, randomize the order of thread-count settings,
record machine load, and report a spread or confidence interval. It would
also measure filtering separately from file I/O and use a monotonic clock for
elapsed-time measurements. For the multi-image case, a process-wide worker
limit or shared thread pool could prevent each image from independently
creating a full worker pool.

## Conclusion

This project demonstrated why threads need clear ownership of work and
explicit synchronization. Dividing the result image into disjoint row ranges
lets workers write independently, while joining them ensures their buffers
are not consumed or freed too early [2]. A mutex is needed for the shared
error counter, but not for read-only input pixels or non-overlapping result
rows.

The measurements showed that concurrency can reduce runtime, but not
linearly: the single-image case improved most up to four workers and only
slightly beyond that, while the 10-image workload performed best at four
workers per image. The unexpected slowdown at eight workers for 10 images
showed that concurrency at multiple levels can compete for the same cores.
If repeating the project, I would cap total workers across all images, use
more controlled and repeated measurements, and separate filtering time from
file I/O to better explain where performance gains come from.

## References

1. Gene M. Amdahl, “Validity of the Single Processor Approach to Achieving
   Large Scale Computing Capabilities,” *Proceedings of the April 18–20, 1967,
   Spring Joint Computer Conference*, AFIPS ’67 (Spring), 1967.
   [https://doi.org/10.1145/1465482.1465560](https://doi.org/10.1145/1465482.1465560).
2. Michael Kerrisk, “pthread_join(3) — Linux manual page,” *man7.org*.
   [https://man7.org/linux/man-pages/man3/pthread_join.3.html](https://man7.org/linux/man-pages/man3/pthread_join.3.html).
