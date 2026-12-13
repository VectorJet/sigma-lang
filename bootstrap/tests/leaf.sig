// leaf.sig — a module whose own nested import (use[ghost]) resolves to a
// file that does not exist. The splicer returns 0 for the missing import,
// exactly as for a top-level missing module, and the use stays a same-file
// forward declaration.
use[ghost];

declare func[top()] return[int] {
    return 1;
}
