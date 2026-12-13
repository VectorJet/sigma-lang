/*
 * std/core/option — helpers over Option[T] = T | null (book 25.5.12, 23.3),
 * called as option.is_some[x]: generic functions of the module.
 *
 * unwrap checks at run time: absence stops the program (R012), the
 * explicit runtime check the book allows in place of a proof.
 */

// declarations only: every module mode may import it (book 18.2.3)
mode[functional];

func is_some[T][x: T | null] return[bool] {
    return match x {
        null => false,
        _ => true,
    };
}

func is_none[T][x: T | null] return[bool] {
    return match x {
        null => true,
        _ => false,
    };
}

func unwrap_or[T][x: T | null, default: T] return[T] {
    return match x {
        null => default,
        T[v] => v,
    };
}

func unwrap[T][x: T | null] return[T] {
    return match x {
        null => panic["option.unwrap of an absent value"],
        T[v] => v,
    };
}
