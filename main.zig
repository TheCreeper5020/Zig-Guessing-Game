const std = @import("std");

const ReadIntegerError = error {
    invalid_integer,
    integer_too_big,
} || std.Io.Reader.Error;

const ReadYesNoError = error {
    invalid_answer,
} || std.Io.Reader.Error;

const GameParams = struct {
    min: i64,
    max: i64,
    guesses: u64,
};

const help_msg =
                \\Usage:
                \\  --help:       display this help message
                \\  --guesses:    set amount of guesses you can have (at least 1, default 5)
                \\  --min:        set the lowest value this program will think of (default 1). This value may be no greater than the max.
                \\  --max:        set the highest value this program will think of (default 10). This value may be no less than the min.
;

fn generate_in_range(rand: std.Random, min: i64, max: i64) i64 {
    if (min > max) {
        return generate_in_range(rand, max, min);
    }
    return min + @mod(rand.int(i64), max - min + 1);
}

fn skip_matching(reader: *std.Io.Reader, predicate: fn(u8) bool) !void {
    while (true) {
        const byte = reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        if (!predicate(byte)) {
            break;
        }
        reader.toss(1);
    }
}

fn read_integer(reader: *std.Io.Reader) ReadIntegerError!i64 {
    try skip_matching(reader, std.ascii.isWhitespace);

    var first = try reader.peekByte();
    if (!std.ascii.isDigit(first) and first != '+' and first != '-') {
        return ReadIntegerError.invalid_integer;
    }

    var sign: i8 = 1;
    if (first == '-') {
        sign = -1;
    }

    if (!std.ascii.isDigit(first)) {
        reader.toss(1);
        first = reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => return ReadIntegerError.invalid_integer,
            else => return err,
        };
        if (!std.ascii.isDigit(first)) return ReadIntegerError.invalid_integer;
    }

    var accumulator: i64 = 0;

    var curr_digit: u8 = try reader.peekByte();
    while (std.ascii.isDigit(curr_digit)) {
        reader.toss(1);
        const num: i8 = sign * @as(i8, @intCast(curr_digit - '0'));

        const shifted_accumulator = @mulWithOverflow(accumulator, 10);
        if (shifted_accumulator[1] == 1) {
            return ReadIntegerError.integer_too_big;
        }

        const result = @addWithOverflow(shifted_accumulator[0], num);
        if (result[1] == 1) {
            return ReadIntegerError.integer_too_big;
        }

        accumulator = result[0];

        curr_digit = reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
    }

    return accumulator;
}

fn read_yes_no(reader: *std.Io.Reader) ReadYesNoError!bool {
    try skip_matching(reader, std.ascii.isWhitespace);

    const byte = try reader.peekByte();
    if (byte != 'y' and byte != 'n') {
        return ReadYesNoError.invalid_answer;
    }

    reader.toss(1);
    return (byte == 'y');
}

pub fn main(init: std.process.Init) !void {
    var game_parameters: GameParams = GameParams {
        .min = @as(i64, 1),
        .max = @as(i64, 10),
        .guesses = @as(u64, 5),
    };

    const io = init.io;

    var stdout_writer = std.Io.File.stdout().writer(io, &.{});
    var stderr_writer = std.Io.File.stderr().writer(io, &.{});

    var read_buffer: [32]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(io, &read_buffer);

    var args_iterator = try init.minimal.args.iterateAllocator(init.gpa);
    defer args_iterator.deinit();

    while (args_iterator.next()) |arg| {
        if (std.mem.eql(u8, arg, "--help")) {
            try stderr_writer.interface.print("{s}\n", .{help_msg});
            return;
        }
        else if (std.mem.eql(u8, arg, "--guesses")) {
            const next_arg = args_iterator.next() orelse {
                try stderr_writer.interface.print("--guesses expects an argument.\n", .{});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
            game_parameters.guesses = std.fmt.parseInt(u64, next_arg, 10) catch {
                try stderr_writer.interface.print("Invalid integer '{s}'.\n", .{next_arg});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
            if (game_parameters.guesses == 0) {
                game_parameters.guesses = 1;
            }
        }
        else if (std.mem.eql(u8, arg, "--min")) {
            const next_arg = args_iterator.next() orelse {
                try stderr_writer.interface.print("--min expects an argument.\n", .{});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
            game_parameters.min = std.fmt.parseInt(i64, next_arg, 10) catch {
                try stderr_writer.interface.print("Invalid integer '{s}'.\n", .{next_arg});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
        }
        else if (std.mem.eql(u8, arg, "--max")) {
            const next_arg = args_iterator.next() orelse {
                try stderr_writer.interface.print("--max expects an argument.\n", .{});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
            game_parameters.max = std.fmt.parseInt(i64, next_arg, 10) catch {
                try stderr_writer.interface.print("Invalid integer '{s}'.\n", .{next_arg});
                try stderr_writer.interface.print("{s}\n", .{help_msg});
                std.process.exit(1);
            };
        }
    }

    if (game_parameters.min > game_parameters.max) {
        try stderr_writer.interface.print("The minimum must be less than or equal to the maximum.\n", .{});
        std.process.exit(1);
    }

    var seed: u64 = undefined;
    std.Io.random(io, std.mem.asBytes(&seed));

    var rng = std.Random.DefaultPrng.init(seed);
    var play_again = true;

    game_loop: while (play_again) {
        const number: i64 = generate_in_range(rng.random(), game_parameters.min, game_parameters.max);

        try stdout_writer.interface.print("I am thinking of a number between {} and {}.\n", .{ game_parameters.min, game_parameters.max });
        try stdout_writer.interface.print("You have {} {s} to guess what it is.\n", .{
            game_parameters.guesses,
            if (game_parameters.guesses == 1) "try" else "tries"
        });
        try stdout_writer.interface.print("Can you guess what it is?\n", .{});

        var guesses = game_parameters.guesses;
        while (guesses > 0) : (guesses -= 1) {
            var guess: i64 = undefined;
            while (true) {
                try stdout_writer.interface.print("{} {s} remaining.\n", .{
                    guesses,
                    if (guesses == 1) "guess" else "guesses"
                });
                try stdout_writer.interface.print("Guess: ", .{});

                guess = read_integer(&stdin_reader.interface) catch |err| switch (err) {
                    error.invalid_integer, error.integer_too_big => {
                        try stdout_writer.interface.print("That's not a valid integer!\n", .{});
                        _ = try stdin_reader.interface.discardDelimiterInclusive('\n');
                        continue;
                    },
                    error.EndOfStream => return,
                    else => return err,
                };
                _ = try stdin_reader.interface.discardDelimiterInclusive('\n');

                if (guess < game_parameters.min or guess > game_parameters.max) {
                    try stdout_writer.interface.print(
                        "The guess is not within range (between {} and {}).\n",
                        .{game_parameters.min, game_parameters.max}
                    );
                }
                else {
                    break;
                }
            }

            if (guess == number) {
                try stdout_writer.interface.print("You got it! That was the correct guess!\n", .{});
                break;
            }
            else if (guess < number) {
                try stdout_writer.interface.print("Sorry, but that guess is too low.\n", .{});
            }
            else if (guess > number) {
                try stdout_writer.interface.print("Sorry, but that guess is too high.\n", .{});
            }
        }

        if (guesses == 0) {
            try stdout_writer.interface.print("You lose! The correct number was {}.\n", .{number});
        }

        while (true) {
            try stdout_writer.interface.print("Care to play again (y/n)?: ", .{});
            play_again = read_yes_no(&stdin_reader.interface) catch |err| switch (err) {
                error.invalid_answer => {
                    try stdout_writer.interface.print("Please answer 'y' or 'n'.\n", .{});
                    _ = try stdin_reader.interface.discardDelimiterInclusive('\n');
                    continue;
                },
                error.EndOfStream => break :game_loop,
                else => return err,
            };
            _ = try stdin_reader.interface.discardDelimiterInclusive('\n');
            break;
        }
    }
}
