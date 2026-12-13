/*
 * std/core/result — helpers over Result[T, E] (book 25.5.13, 23.4), called as
 * result.is_ok[r]: generic functions of the module. Payload extraction
 * stays rejected (S044): unwrap_or names the fallback, map passes an Err
 * through.
 */

// declarations only: every module mode may import it (book 18.2.3)
mode[functional];

func is_ok[T, E][r: Result[T, E]] return[bool] {
    return match r {
        Ok[v] => true,
        Err[e] => false,
    };
}

func is_err[T, E][r: Result[T, E]] return[bool] {
    return match r {
        Ok[v] => false,
        Err[e] => true,
    };
}

func unwrap_or[T, E][r: Result[T, E], default: T] return[T] {
    return match r {
        Ok[v] => v,
        Err[e] => default,
    };
}

// f applied to an Ok's payload; an Err unchanged
func map[T, E][r: Result[T, E], f: noescape closure[T] return[T]] return[Result[T, E]] {
    return match r {
        Ok[v] => Ok[f[v]],
        Err[e] => Err[e],
    };
}
