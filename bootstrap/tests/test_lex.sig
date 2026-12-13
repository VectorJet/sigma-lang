// Sigma lexer test — covers all major token categories
// skip

use[std.io];
use[std.math];

const[float.positive][learning_rate] = 0.001;
const[int.natural][epochs] = 1000;

store[model] {
    mut var[w];
    mut var[b];
}

declare func[main] {
    store[user] {
        str[name];
        int[age];
    }

    op io.in[str][user[name]];
    op io.out[str]["hello", user[name]];
}

declare func[add(x, y)] return[int] {
    expr[result] = x + y;
    result
}

declare func[factorial(x)] return[int.natural] {
    base[x → 0] { 1 }
    factorial[x - 1] * x
} return

declare func[binary_search(arr, target)] return[int | null] {
    store[bounds] {
        mut int[lo];
        mut int[hi];
    }

    op set[bounds[lo]] = 0;
    op set[bounds[hi]] = arr[len] - 1;

    limit[i → ∞][bounds[lo] <= bounds[hi]][] {
        expr[mid] = (bounds[lo] + bounds[hi]) / 2;

        declare pred[bool][hit] = arr[mid] == target;

        hit → { mid };
        !hit[arr[mid] < target] → { op set[bounds[lo]] = mid + 1; };
        !hit[true] → { op set[bounds[hi]] = mid - 1; };
    }

    null
} return

/*
    multi-line comment
    matrix literal test
*/

declare func[train(x, y)] return[void] {
    const[float.positive][lr] = 0.001;
    const[float.real][ε]     = 0.0001;

    expr[pred] = model[w] * x + model[b];
    expr[loss] = (pred - y)^2;

    limit[ε][loss < ε] {
        eval void math.minimize[loss] over[model[w], model[b]];
    }
}
