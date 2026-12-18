/*
 * Copyright (c) 2008-2026 Jonathan Schleifer <js@nil.im>
 *
 * All rights reserved.
 *
 * This program is free software: you can redistribute it and/or modify it
 * under the terms of the GNU Lesser General Public License version 3.0 only,
 * as published by the Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE. See the GNU Lesser General Public License
 * version 3.0 for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * version 3.0 along with this program. If not, see
 * <https://www.gnu.org/licenses/>.
 */

/* Unfortunately this is the only way to make all GCC versions happy. */
#pragma GCC system_header

#ifdef __clang__
/*
 * This is not great, but the only way to make it work across all Clang
 * versions - with the obvious downside that it ignores warnings about *all*
 * GNU extensions in any file using this header.
 */
# pragma clang diagnostic ignored "-Wgnu"
/*
 * Some older versions of Clang fully expand the macro first and then turn it
 * into a string, resulting in really long strings and potentially a warning
 * about exceeding the maximum ISO C99 length of 4095.
 */
# pragma clang diagnostic ignored "-Woverlength-strings"
#endif

/** @file */

/**
 * @brief Asserts that the specified condition holds.
 *
 * @param condition The condition to check
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssert(condition, ...)                    \
  _OTAssertImpl(self, _cmd, condition, @#condition, \
    @__FILE__, __LINE__, ## __VA_ARGS__, nil)

/**
 * @brief Asserts that the specified condition is true.
 *
 * @param condition The condition to check
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertTrue(condition, ...)            \
  OTAssert((condition) == true, ## __VA_ARGS__)

/**
 * @brief Asserts that the specified condition is false.
 *
 * @param condition The condition to check
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertFalse(condition, ...)            \
  OTAssert((condition) == false, ## __VA_ARGS__)

/**
 * @brief Asserts that the two values are equal.
 *
 * @param a The value to check
 * @param b The expected value
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertEqual(a, b, ...) OTAssert(a == b, ## __VA_ARGS__)

/**
 * @brief Asserts that the two values are not equal.
 *
 * @param a The value to check
 * @param b The value `a` should not have
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertNotEqual(a, b, ...) OTAssert(a != b, ## __VA_ARGS__)

/**
 * @brief Asserts that the value is less than another value.
 *
 * @param a The value to check
 * @param b The value `a` should be less than
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertLessThan(a, b, ...) OTAssert(a < b, ## __VA_ARGS__)

/**
 * @brief Asserts that the value is less than or equal to another value.
 *
 * @param a The value to check
 * @param b The value `a` should be less than or equal to
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertLessThanOrEqual(a, b, ...) OTAssert(a <= b, ## __VA_ARGS__)

/**
 * @brief Asserts that the value is greater than another value.
 *
 * @param a The value to check
 * @param b The value `a` should be greater than
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertGreaterThan(a, b, ...) OTAssert(a > b, ## __VA_ARGS__)

/**
 * @brief Asserts that the value is greater than or equal to another value.
 *
 * @param a The value to check
 * @param b The value `a` should be greater than or equal to
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertGreaterThanOrEqual(a, b, ...) OTAssert(a >= b, ## __VA_ARGS__)

/**
 * @brief Asserts that the two objects are equal.
 *
 * @param a The object to check
 * @param b The object `a` is expected to be equal to
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertEqualObjects(a, b, ...) OTAssert([a isEqual: b], ## __VA_ARGS__)

/**
 * @brief Asserts that the two objects are not equal.
 *
 * @param a The object to check
 * @param b The object `a` is expected to be not equal to
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertNotEqualObjects(a, b, ...)  \
  OTAssert(![a isEqual: b], ## __VA_ARGS__)

/**
 * @brief Asserts that the specified object is `nil`.
 *
 * @param object The object that should be `nil`
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertNil(object, ...) OTAssert(object == nil, ## __VA_ARGS__)

/**
 * @brief Asserts that the specified object is not `nil`.
 *
 * @param object The object that should not be `nil`
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertNotNil(object, ...) OTAssert(object != nil, ## __VA_ARGS__)

/**
 * @brief Asserts that the specified expression throws an exception.
 *
 * @param expression The expression that should throw
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertThrows(expression, ...)     \
    do {                                    \
        bool OTThrown = false;              \
        @try {                              \
            expression;                     \
        } @catch (id e) {                   \
            OTThrown = true;                \
        }                                   \
        OTAssert(OTThrown, ## __VA_ARGS__); \
    } while (false)

/**
 * @brief Asserts that the specified expression throws a specific exception.
 *
 * @param expression The expression that should throw
 * @param exception The exception the expression should throw (as just the
 *                  class name, without quotes)
 * @param ... An optional format string to print if the assertion failed,
 *            followed by optional arguments
 */
#define OTAssertThrowsSpecific(expression, exception, ...) \
    do {                                                   \
        bool OTThrown = false;                             \
        @try {                                             \
            expression;                                    \
        } @catch (exception *e) {                          \
            OTThrown = true;                               \
        }                                                  \
        OTAssert(OTThrown, ## __VA_ARGS__);                \
    } while (false)

/**
 * @brief Skips the current test, making it neither fail nor succeed.
 *
 * @param ... An optional format string to print why the test was skipped,
 *            followed by optional arguments
 */
#define OTSkip(...)                                                 \
  _OTSkipImpl(self, _cmd, @__FILE__, __LINE__, ## __VA_ARGS__, nil)

#ifdef __cplusplus
extern "C" {
#endif
extern void _OTAssertImpl(id testCase, SEL test, bool condition,
  OFString *check, OFString *file, size_t line, ...);
extern void _OTSkipImpl(id testCase, SEL test, OFString *file, size_t line,
  ...);
#ifdef __cplusplus
}
#endif
