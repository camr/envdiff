package main

import (
	"bufio"
	"flag"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"
)

const version = "1.0.0"

// ANSI codes — only emitted when color is enabled
const (
	ansiReset  = "\033[0m"
	ansiRed    = "\033[31m"
	ansiGreen  = "\033[32m"
	ansiYellow = "\033[33m"
	ansiDim    = "\033[2m"
)

type envMap map[string]string

func main() {
	verbose := flag.Bool("v", false, "also print keys with identical values")
	noColor := flag.Bool("no-color", false, "disable colored output")
	ver := flag.Bool("version", false, "print version and exit")
	flag.Usage = usage
	flag.Parse()

	if *ver {
		fmt.Println(version)
		os.Exit(0)
	}

	if flag.NArg() != 2 {
		usage()
		os.Exit(2)
	}

	color := !*noColor && os.Getenv("NO_COLOR") == "" && isTerminal(os.Stdout)

	a, err := parseFile(flag.Arg(0))
	if err != nil {
		fmt.Fprintf(os.Stderr, "envdiff: %s: %v\n", flag.Arg(0), err)
		os.Exit(2)
	}
	b, err := parseFile(flag.Arg(1))
	if err != nil {
		fmt.Fprintf(os.Stderr, "envdiff: %s: %v\n", flag.Arg(1), err)
		os.Exit(2)
	}

	out, hasDiffs := render(flag.Arg(0), flag.Arg(1), a, b, *verbose, color)
	if out != "" {
		fmt.Print(out)
	}

	if hasDiffs {
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: envdiff [flags] <file-a> <file-b>")
	fmt.Fprintln(os.Stderr)
	fmt.Fprintln(os.Stderr, "Diff two .env files by key. Values are never shown.")
	fmt.Fprintln(os.Stderr, "Use - to read file-a from stdin.")
	fmt.Fprintln(os.Stderr)
	fmt.Fprintln(os.Stderr, "flags:")
	flag.PrintDefaults()
	fmt.Fprintln(os.Stderr)
	fmt.Fprintln(os.Stderr, "exit codes:")
	fmt.Fprintln(os.Stderr, "  0  files are equivalent (or identical keys when -v is set)")
	fmt.Fprintln(os.Stderr, "  1  differences found")
	fmt.Fprintln(os.Stderr, "  2  error (bad args, file not found, etc.)")
}

func parseFile(path string) (envMap, error) {
	if path == "-" {
		return parse(os.Stdin)
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return parse(f)
}

func parse(r io.Reader) (envMap, error) {
	m := make(envMap)
	scanner := bufio.NewScanner(r)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		line = strings.TrimPrefix(line, "export ")
		idx := strings.IndexByte(line, '=')
		if idx < 0 {
			continue
		}
		key := strings.TrimSpace(line[:idx])
		if key == "" {
			continue
		}
		val := line[idx+1:]
		if len(val) >= 2 {
			q := val[0]
			if (q == '"' || q == '\'') && val[len(val)-1] == q {
				val = val[1 : len(val)-1]
			}
		}
		m[key] = val
	}
	return m, scanner.Err()
}

func render(nameA, nameB string, a, b envMap, verbose, color bool) (string, bool) {
	keys := allKeys(a, b)

	var removed, added, changed, same []string
	for _, k := range keys {
		av, inA := a[k]
		bv, inB := b[k]
		switch {
		case inA && !inB:
			removed = append(removed, k)
		case !inA && inB:
			added = append(added, k)
		case inA && inB && av != bv:
			changed = append(changed, k)
		default:
			same = append(same, k)
		}
	}

	hasDiffs := len(removed)+len(added)+len(changed) > 0
	if !hasDiffs && !verbose {
		return "", false
	}

	var sb strings.Builder

	header := fmt.Sprintf("--- %s  +++ %s\n", nameA, nameB)
	sb.WriteString(colorize(color, ansiDim, header))

	var parts []string
	if n := len(removed); n > 0 {
		parts = append(parts, fmt.Sprintf("%d removed", n))
	}
	if n := len(added); n > 0 {
		parts = append(parts, fmt.Sprintf("%d added", n))
	}
	if n := len(changed); n > 0 {
		parts = append(parts, fmt.Sprintf("%d changed", n))
	}
	if verbose {
		if n := len(same); n > 0 {
			parts = append(parts, fmt.Sprintf("%d same", n))
		}
	}
	if len(parts) > 0 {
		sb.WriteString(colorize(color, ansiDim, strings.Join(parts, ", ")+"\n"))
	}
	sb.WriteByte('\n')

	for _, k := range removed {
		sb.WriteString(colorize(color, ansiRed, fmt.Sprintf("- %-40s  (only in %s)\n", k, nameA)))
	}
	for _, k := range added {
		sb.WriteString(colorize(color, ansiGreen, fmt.Sprintf("+ %-40s  (only in %s)\n", k, nameB)))
	}
	for _, k := range changed {
		sb.WriteString(colorize(color, ansiYellow, fmt.Sprintf("~ %-40s  (changed)\n", k)))
	}
	if verbose {
		for _, k := range same {
			sb.WriteString(colorize(color, ansiDim, fmt.Sprintf("= %-40s  (same)\n", k)))
		}
	}

	return sb.String(), hasDiffs
}

func colorize(on bool, code, s string) string {
	if !on {
		return s
	}
	return code + s + ansiReset
}

func allKeys(a, b envMap) []string {
	seen := make(map[string]struct{}, len(a)+len(b))
	for k := range a {
		seen[k] = struct{}{}
	}
	for k := range b {
		seen[k] = struct{}{}
	}
	keys := make([]string, 0, len(seen))
	for k := range seen {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func isTerminal(f *os.File) bool {
	fi, err := f.Stat()
	if err != nil {
		return false
	}
	return fi.Mode()&os.ModeCharDevice != 0
}
