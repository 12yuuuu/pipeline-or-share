/*
 * GenAI use: I wrote the first version of this design myself. GPT-6 Sol
 * wrote the later versions, including this file, after I confirmed each
 * change; Claude Opus 5.5 and I checked them. I code-reviewed the complete
 * file and wrote all comments myself, except the block marked "Original
 * comment from the provided source file".
 */
module lab1 #
(
	parameter WIDTHIN = 16,		// Input format is Q2.14 (2 integer bits + 14 fractional bits = 16 bits)
	parameter WIDTHOUT = 32,	// Intermediate/Output format is Q7.25 (7 integer bits + 25 fractional bits = 32 bits)
	// Taylor coefficients for the first six terms in Q2.14 format
	parameter [WIDTHIN-1:0] A0 = 16'b01_00000000000000, // a0 = 1
	parameter [WIDTHIN-1:0] A1 = 16'b01_00000000000000, // a1 = 1
	parameter [WIDTHIN-1:0] A2 = 16'b00_10000000000000, // a2 = 1/2
	parameter [WIDTHIN-1:0] A3 = 16'b00_00101010101010, // a3 = 1/6
	parameter [WIDTHIN-1:0] A4 = 16'b00_00001010101010, // a4 = 1/24
	parameter [WIDTHIN-1:0] A5 = 16'b00_00000010001000  // a5 = 1/120
)
(
	input clk,
	input reset,	
	
	input i_valid,
	input i_ready,
	output o_valid,
	output o_ready,
	
	input [WIDTHIN-1:0] i_x,
	output [WIDTHOUT-1:0] o_y
);

/*
 * Original comment from the provided source file:
 *
 * Output value could overflow (32-bit output, and 16-bit inputs multiplied
 * together repeatedly). Don't worry about that -- assume that only the bottom
 * 32 bits are of interest, and keep them.
 */

/*
 * Design overview:
 * Arithmetic formats and truncation match the original 16-bit / 32-bit design
 * All pipeline registers hold their values when the downstream receiver is not ready
 * The top-level interface follows the assignment's ready-gated valid protocol
 */

// Store the input x for use in the pipeline
// And the final output value
logic [WIDTHIN-1:0] x;
logic [WIDTHOUT-1:0] y_Q;

// h holds the partial Horner result, and x is the input
// Each register holds the current value of h and x for each stage of the pipeline
logic [WIDTHOUT-1:0] h1, h2, h3, h4;
logic [WIDTHIN-1:0] x1, x2, x3, x4;

// Registers holding scaled multiplication results, before coefficient addition
logic [WIDTHOUT-1:0] p0, p1, p2, p3, p4;

// Registers holding the original x for the SAME samples as p0-p3
// Forward these values to x1-x4 for the next Horner multiplication
logic [WIDTHIN-1:0] x_m0, x_m1, x_m2, x_m3;

// Valid flags for each stage of the pipeline
logic valid_x, valid_h1, valid_h2, valid_h3, valid_h4, valid_y;
logic valid_m0, valid_m1, valid_m2, valid_m3, valid_m4;

// Delay x and valid alongside the first internal product register
// of Mult1, Mult2, and Mult3. Mult4 only needs a valid delay
logic [WIDTHIN-1:0] x_p1, x_p2, x_p3;
logic valid_p1, valid_p2, valid_p3, valid_p4;

// Mult1 has two additional internal product registers (Q2 and Q3)
// Delay x and valid by two more cycles to stay aligned with them
logic [WIDTHIN-1:0] x_p1_extra, x_p1_extra2;
logic valid_p1_extra, valid_p1_extra2;

// Mult4 has one additional lo/hi product register stage (Q2)
// Delay valid by one more cycle
// x is no longer needed after Mult4
logic valid_p4_extra;

// These bounds apply only to the original coefficients and unsigned 16-bit inputs
localparam H1_BITS = 22;
localparam H2_BITS = 24;
localparam H3_BITS = 27;
localparam H4_BITS = 29;

logic enable;

// Signals for computing the y output
logic [WIDTHOUT-1:0] m0_out; // A5 * x
logic [WIDTHOUT-1:0] a0_out; // A5 * x + A4
logic [WIDTHOUT-1:0] m1_out; // (A5 * x + A4) * x
logic [WIDTHOUT-1:0] a1_out; // (A5 * x + A4) * x + A3
logic [WIDTHOUT-1:0] m2_out; // ((A5 * x + A4) * x + A3) * x
logic [WIDTHOUT-1:0] a2_out; // ((A5 * x + A4) * x + A3) * x + A2
logic [WIDTHOUT-1:0] m3_out; // (((A5 * x + A4) * x + A3) * x + A2) * x
logic [WIDTHOUT-1:0] a3_out; // (((A5 * x + A4) * x + A3) * x + A2) * x + A1
logic [WIDTHOUT-1:0] m4_out; // ((((A5 * x + A4) * x + A3) * x + A2) * x + A1) * x
logic [WIDTHOUT-1:0] a4_out; // ((((A5 * x + A4) * x + A3) * x + A2) * x + A1) * x + A0
logic [WIDTHOUT-1:0] y_D;

assign enable = i_ready;

mult16x16 Mult0 (.i_dataa(A5), .i_datab(x), .o_res(m0_out));    // A5 * x -> m0_out -> p0
addr32p16 Addr0 (.i_dataa(p0), .i_datab(A4), .o_res(a0_out));   // p0 + A4 -> a0_out -> h1

mult_horner_logic #(.A_WIDTH(H1_BITS)) Mult1 (                  // h1 * x1 -> m1_out -> p1
    .clk(clk), .enable(enable),
    .i_dataa(h1), .i_datab(x1), .o_res(m1_out)
);
addr32p16 Addr1 (.i_dataa(p1), .i_datab(A3), .o_res(a1_out));   // p1 + A3 -> a1_out -> h2

mult_horner27_dsp #(.A_WIDTH(H2_BITS)) Mult2 (                  // h2 * x2 -> m2_out -> p2
    .clk(clk), .enable(enable),
    .i_dataa(h2), .i_datab(x2), .o_res(m2_out)
);
addr32p16 Addr2 (.i_dataa(p2), .i_datab(A2), .o_res(a2_out));   // p2 + A2 -> a2_out -> h3

mult_horner27_dsp #(.A_WIDTH(H3_BITS)) Mult3 (                  // h3 * x3 -> m3_out -> p3
    .clk(clk), .enable(enable),
    .i_dataa(h3), .i_datab(x3), .o_res(m3_out)
);
addr32p16 Addr3 (.i_dataa(p3), .i_datab(A1), .o_res(a3_out));   // p3 + A1 -> a3_out -> h4

mult_horner27_dsp #(.A_WIDTH(H4_BITS), .EXTRA_SPLIT_STAGE(1'b1)) Mult4 (    // h4 * x4 -> m4_out -> p4
    .clk(clk), .enable(enable),
    .i_dataa(h4), .i_datab(x4), .o_res(m4_out)
);
addr32p16 Addr4 (.i_dataa(p4), .i_datab(A0), .o_res(a4_out));   // p4 + A0 -> a4_out -> y_Q

assign y_D = a4_out;

// When enable is 1, all registers update at the same rising clock edge
// Each assignment uses the values from before that edge
always_ff @(posedge clk) begin
    if (enable) begin
        // Stage 1
        x <= i_x;                       // Capture the new input

        // Stage 2
        p0 <= m0_out;                   // Store the scaled A5 * x result
        x_m0 <= x;                      // Keep the same sample's original x

        // Stage 3
        h1 <= a0_out;                   // Store p0 + A4
        x1 <= x_m0;                     // Keep x aligned with h1

        // Stage 4: product_Q is updated inside Mult1
        x_p1 <= x1;                     // Keep x aligned with product_Q

        // Stage 5: product_Q2 is updated inside Mult1
        x_p1_extra <= x_p1;             // Keep x aligned with product_Q2

        // Stage 6: product_Q3 is updated inside Mult1
        x_p1_extra2 <= x_p1_extra;      // Keep x aligned with product_Q3

        // Stage 7
        p1 <= m1_out;                   // Store Mult1's scaled result
        x_m1 <= x_p1_extra2;            // Keep x aligned with p1

        // Stage 8
        h2 <= a1_out;                   // Store p1 + A3
        x2 <= x_m1;                     // Keep x aligned with h2

        // Stage 9: product_Q is updated inside Mult2
        x_p2 <= x2;                     // Keep x aligned with product_Q

        // Stage 10
        p2 <= m2_out;                   // Store Mult2's scaled result
        x_m2 <= x_p2;                   // Keep x aligned with p2

        // Stage 11
        h3 <= a2_out;                   // Store p2 + A2
        x3 <= x_m2;                     // Keep x aligned with h3

        // Stage 12: product_Q is updated inside Mult3
        x_p3 <= x3;                     // Keep x aligned with product_Q

        // Stage 13
        p3 <= m3_out;                   // Store Mult3's scaled result
        x_m3 <= x_p3;                   // Keep x aligned with p3

        // Stage 14
        h4 <= a3_out;                   // Store p3 + A1
        x4 <= x_m3;                     // Keep x aligned with h4

        // Stage 15: lo/hi product_Q registers update inside Mult4
        // Stage 16: lo/hi product_Q2 registers update inside Mult4

        // Stage 17
        p4 <= m4_out;                   // Store Mult4's combined, scaled result

        // Stage 18: y_Q updates in the separate output always_ff block
    end
end

// Each valid flag follows its data through one pipeline stage
// Reset clears all valid flags to discard unfinished results and sets y_Q to zero
// When enable is high, data and valid flags advance together
// Otherwise, they hold
always_ff @(posedge clk) begin
    if (reset) begin
        y_Q <= '0;
        valid_x <= 1'b0;
        valid_h1 <= 1'b0;
        valid_h2 <= 1'b0;
        valid_h3 <= 1'b0;
        valid_h4 <= 1'b0;
        valid_y <= 1'b0;
        valid_m0 <= 1'b0;
        valid_m1 <= 1'b0;
        valid_m2 <= 1'b0;
        valid_m3 <= 1'b0;
        valid_m4 <= 1'b0;
        valid_p1 <= 1'b0;
        valid_p1_extra <= 1'b0;
        valid_p1_extra2 <= 1'b0;
        valid_p2 <= 1'b0;
        valid_p3 <= 1'b0;
        valid_p4 <= 1'b0;
        valid_p4_extra <= 1'b0;
    end else if (enable) begin
        valid_x <= i_valid;
        valid_m0 <= valid_x;
        valid_h1 <= valid_m0;
        valid_p1 <= valid_h1;
        valid_p1_extra <= valid_p1;
        valid_p1_extra2 <= valid_p1_extra;
        valid_m1 <= valid_p1_extra2;
        valid_h2 <= valid_m1;
        valid_p2 <= valid_h2;
        valid_m2 <= valid_p2;
        valid_h3 <= valid_m2;
        valid_p3 <= valid_h3;
        valid_m3 <= valid_p3;
        valid_h4 <= valid_m3;
        valid_p4 <= valid_h4;
        valid_p4_extra <= valid_p4;
        valid_m4 <= valid_p4_extra;
        y_Q <= y_D;
        valid_y <= valid_m4;
    end
end

assign o_y = y_Q;
assign o_ready = i_ready;
assign o_valid = valid_y & i_ready;

endmodule

/*******************************************************************************************/

// Multiplier module for the first 16x16 multiplication
module mult16x16 (
	input  [15:0] i_dataa,
	input  [15:0] i_datab,
	output [31:0] o_res
);

logic [31:0] result;

always_comb begin
	result = i_dataa * i_datab;
end

// Q2.14 * Q2.14 produces a Q4.28 product
// Drop three fractional bits and zero-extend the result to Q7.25
assign o_res = {3'b000, result[31:3]};

endmodule

/*******************************************************************************************/

// For h up to 27 bits, request a single DSP multiplication by the 16-bit x
// For wider h, multiply the low 27 bits in DSP and the remaining high bits in ALM
module mult_horner27_dsp #(
    parameter A_WIDTH = 32,
    parameter bit EXTRA_SPLIT_STAGE = 1'b0
)(
    input clk,
    input enable,
    input [31:0] i_dataa,
    input [15:0] i_datab,
    output [31:0] o_res
);
// Build a direct multiplier if A_WIDTH <= 27; otherwise, build a split multiplier
// This choice is fixed when the hardware is created
generate
    if (A_WIDTH <= 27) begin : g_fit    // g_fit is the name of this generate block

        // Tell Quartus to implement this multiplication using DSP hardware
        (* multstyle = "dsp" *) logic [A_WIDTH+15:0] product_Q;

        // Store h * x on each rising clock edge when enable is high
        always_ff @(posedge clk) begin
            if (enable) begin
                product_Q <= i_dataa[A_WIDTH-1:0] * i_datab;
            end
        end

        // Shift the stored product right by 14 bits to restore 25 fractional bits
        assign o_res = product_Q >> 14;

    end else begin : g_split            // g_split is the name of this generate block

        // Tell Quartus to implement this multiplication using DSP hardware
        (* multstyle = "dsp" *) logic [42:0] product_lo_Q;
        // Tell Quartus to implement this multiplication using ALM logic
        (* multstyle = "logic" *) logic [A_WIDTH-12:0] product_hi_Q;

        // Optional second-stage registers for the full low and high products
        logic [42:0] product_lo_Q2;             // 27 x 16, 43-bit product
        logic [A_WIDTH-12:0] product_hi_Q2;     // 2 x 16, 18-bit product (A_WIDTH = 29)

        // 32-bit terms after shifting, ready for the final addition
        // low_term = low product >> 14; high_term = high product << 13
        logic [31:0] low_term, high_term;

        // Multiply the low and high parts of h by the same x
        // Store both products in Q
        // Optionally delay them by one more cycle in Q2
        always_ff @(posedge clk) begin
            if (enable) begin
                product_lo_Q <= i_dataa[26:0] * i_datab;
                product_hi_Q <= i_dataa[A_WIDTH-1:27] * i_datab;
                if (EXTRA_SPLIT_STAGE) begin
                    product_lo_Q2 <= product_lo_Q;
                    product_hi_Q2 <= product_hi_Q;
                end
            end
        end

        // Low product has 43 bits [42:0]
        // Discard bits [13:0], keep 29 bits [42:14], and prepend 3 zeros to make 32 bits
        assign low_term = EXTRA_SPLIT_STAGE
                        ? {3'b000, product_lo_Q2[42:14]}
                        : {3'b000, product_lo_Q[42:14]};
        // The high part starts at h bit 27
        // Restore its position and apply the 14-bit scaling: left shift by 27 - 14 = 13
        assign high_term = EXTRA_SPLIT_STAGE
                         ? (product_hi_Q2 << 13)
                         : (product_hi_Q << 13);

        // Combine the two shifted products without adding another register
        assign o_res = low_term + high_term;
    end
endgenerate

endmodule

/*******************************************************************************************/

// Multiply h by x using ALM logic
// Keep the full product through three register stages

// Default to ALM logic for all multiplications inside this module
(* multstyle = "logic" *)
module mult_horner_logic #(
    parameter A_WIDTH = 32
)(
    input clk,
    input enable,
    input [31:0] i_dataa,
    input [15:0] i_datab,
    output [31:0] o_res
);

// Store the full h * x product
// For Mult1, A_WIDTH = 22, so the full product needs 38 bits
logic [A_WIDTH+15:0] product_Q;

// Pass the full product through two additional pipeline stages
logic [A_WIDTH+15:0] product_Q2, product_Q3;

// Advance all three product registers when enable is high
// Otherwise, they keep their current values
always_ff @(posedge clk) begin
    if (enable) begin
        product_Q <= i_dataa[A_WIDTH-1:0] * i_datab;
        product_Q2 <= product_Q;
        product_Q3 <= product_Q2;
    end
end

// Shift the third register's product right by 14 bits
// to convert from 39 fractional bits back to 25 fractional bits
assign o_res = product_Q3 >> 14;

endmodule

/*******************************************************************************************/

// Adder module for all the 32b+16b addition operations 
module addr32p16 (
	input [31:0] i_dataa,
	input [15:0] i_datab,
	output [31:0] o_res
);

// The 16-bit Q2.14 input needs to be aligned with the 32-bit Q7.25 input by zero padding
assign o_res = i_dataa + {5'b00000, i_datab, 11'b00000000000};

endmodule

/*******************************************************************************************/
