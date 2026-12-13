use[std.fs];
use[std.io];

const[str][data_file] = "test_data.txt";

declare func[main]() return[void] {
    // Load a file into memory via mmap
    op fs.load[data_file];

    // Print the file size
    op io.out[int][fs[file_size]];
    op io.out[str]["\n"];

    // Walk the mapped bytes and print them
    expr[map_ptr] = fs[file_ptr];
    expr[i] = 0;
    limit[][i < fs[file_size]][i += 1] {
        op io.out[byte][deref[map_ptr + i]];
    }
    op io.out[str]["\n"];

    // Unmap and close
    op fs.unload[];
}
