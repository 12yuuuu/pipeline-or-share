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

    // o_valid = valid_y & i_ready
    output logic o_valid,

    // Driven by combinational FSM control
    output logic o_ready,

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
 * Reuse one multiplier and one adder for five FSM-controlled Horner steps
 * Keep intermediate results in acc_Q and the final result in y_Q
 * Wait at the final step if the output register is occupied
 * Preserve the original fixed-point formats, truncation, and ready-gated output valid
 */

// Store the input x for the Horner steps
logic [WIDTHIN-1:0] x;

// Store the current intermediate result and the final output
logic [WIDTHOUT-1:0] acc_Q, y_Q;

// Signals for the scaled multiplication result and next calculation result
logic [WIDTHOUT-1:0] mult_out, y_D;

// The coefficient selected for the current Horner step, in Q2.14 format (A4-A0)
logic [WIDTHIN-1:0] coefficient;

// Select the coefficient: 4 for A4, 3 for A3, 2 for A2, 1 for A1, 0 for A0
logic [2:0] coef_sel;

// Control when to capture x, initialize or update acc_Q, and store y_Q
logic x_en, acc_init_en, acc_en, result_en;

// Track whether y_Q holds a valid result and whether a new result can be stored
logic valid_y, output_slot_free;

// 6 FSM states
typedef enum logic [2:0] {
    IDLE, CALC_A4, CALC_A3, CALC_A2, CALC_A1, CALC_A0
} state_t;

// FSM state registers
state_t current_state;
state_t next_state;

// These bounds apply only to the original coefficients and unsigned 16-bit inputs
// The intermediate accumulator values fit within 29 bits for the original coefficients
localparam ACC_BITS = 29;

// Allow a new result if y_Q is empty or its current result will be accepted
assign output_slot_free = (valid_y == 1'b0) || i_ready;

// Assert o_valid when y_Q holds a valid result and the receiver is ready
assign o_valid = valid_y & i_ready;

// Multiply acc_Q by x and shift the product right by 14 bits
shared_mult29_split #(.A_WIDTH(ACC_BITS)) Mult0 (
    .i_dataa(acc_Q),
    .i_datab(x),
    .o_res(mult_out)
);

// Add the selected coefficient after converting it to Q7.25
shared_addr32p16 Addr0 (
    .i_dataa(mult_out),
    .i_datab(coefficient),
    .o_res(y_D)
);

// Select one coefficient for the current Horner step
always_comb begin
    coefficient = '0;
    case (coef_sel)
        3'b100: coefficient = A4;
        3'b011: coefficient = A3;
        3'b010: coefficient = A2;
        3'b001: coefficient = A1;
        3'b000: coefficient = A0;
        default: coefficient = '0;
    endcase
end

// Decide the next state, coefficient selection, and register enables
// The state and data registers update later at the rising clock edge
always_comb begin
    next_state = current_state;

    // Disable all data-register updates unless the current state enables them
    x_en = 1'b0;
    acc_init_en = 1'b0;
    acc_en = 1'b0;
    result_en = 1'b0;
    o_ready = 1'b0;

    // Select A0 by default
    coef_sel = 3'b000;

    case (current_state)
        IDLE: begin
            o_ready = 1'b1;                 // Ready to accept a new input
            if (i_valid) begin              // if a valid input is available
                x_en = 1'b1;                // Enable capturing i_x into x
                acc_init_en = 1'b1;         // Enable loading A5 in Q7.25 into acc_Q
                next_state = CALC_A4;       // Enter CALC_A4 at the next rising clock edge
            end
        end
       CALC_A4: begin
            acc_en = 1'b1;                  // Enable storing h1 in acc_Q
            coef_sel = 3'b100;              // Select A4 for this Horner step
            next_state = CALC_A3;           // Enter CALC_A3 at the next rising clock edge
        end

        CALC_A3: begin
            acc_en = 1'b1;                  // Enable storing h2 in acc_Q
            coef_sel = 3'b011;              // Select A3 for this Horner step
            next_state = CALC_A2;           // Enter CALC_A2 at the next rising clock edge
        end

        CALC_A2: begin
            acc_en = 1'b1;                  // Enable storing h3 in acc_Q
            coef_sel = 3'b010;              // Select A2 for this Horner step
            next_state = CALC_A1;           // Enter CALC_A1 at the next rising clock edge
        end

        CALC_A1: begin
            acc_en = 1'b1;                  // Enable storing h4 in acc_Q
            coef_sel = 3'b001;              // Select A1 for this Horner step
            next_state = CALC_A0;           // Enter CALC_A0 at the next rising clock edge
        end
        CALC_A0: begin
            coef_sel = 3'b000;              // Select A0 for the final Horner step

            // Stay here if y_Q holds a valid result and i_ready is low
            if (output_slot_free) begin     // If the output register can accept this result
                result_en = 1'b1;           // Enable storing the final result in y_Q
                o_ready = 1'b1;             // Ready to accept the next input

                if (i_valid) begin          // if a new valid input is available
                    x_en = 1'b1;            // Enable capturing the next input into x
                    acc_init_en = 1'b1;     // Enable loading A5 in Q7.25 for the next input
                    next_state = CALC_A4;   // Enter CALC_A4 at the next rising clock edge
                end else begin
                    next_state = IDLE;      // Return to IDLE at the next rising clock edge
                end
            end
        end
        default: begin
            next_state = IDLE;              // Default to IDLE state
        end
    endcase
end

// Update the state and enabled registers at each rising clock edge
always_ff @(posedge clk) begin
    if (reset) begin
        // Return to IDLE and clear all stored data and output valid
        current_state <= IDLE;
        x <= '0;
        acc_Q <= '0;
        y_Q <= '0;
        valid_y <= 1'b0;
    end else begin
        // Enter the state selected by the FSM
        current_state <= next_state;

        if (x_en) begin
            x <= i_x;   // Capture the new input
        end

        if (acc_init_en) begin
            // Initialize acc_Q directly with A5 converted to Q7.25
            acc_Q <= {5'b00000, A5, 11'b00000000000};
        end else if (acc_en) begin
            acc_Q <= y_D;   // Store the next intermediate result
        end

        // y_D uses x and acc_Q from before this clock edge
        if (result_en) begin
            // Store the current input's final result
            y_Q <= y_D;
            // Mark the stored result as valid
            valid_y <= 1'b1;
        end else if (i_ready) begin
            // Keep the number in y_Q
            // Set valid_y to 0: no answer is waiting to be received
            valid_y <= 1'b0;    
        end
    end
end

// Connect the stored answer in y_Q to the output o_y
assign o_y = y_Q;

endmodule

/*******************************************************************************************/

// One shared multiplication unit, with the original unsigned truncation
module shared_mult29_split #(
    parameter A_WIDTH = 29  // Number of effective accumulator bits used in multiplication
)(
    input [31:0] i_dataa,
    input [15:0] i_datab,
    output [31:0] o_res
);

// Request DSP hardware for the low-part multiplication
(* multstyle = "dsp" *) logic [42:0] product_lo;

// Request ALM logic for the high-part multiplication
(* multstyle = "logic" *) logic [A_WIDTH-12:0] product_hi;

// 32-bit terms after shifting, ready for the final addition
logic [31:0] low_term, high_term;


assign product_lo = i_dataa[26:0] * i_datab;            // Low 27 bits of acc_Q * x
assign product_hi = i_dataa[A_WIDTH-1:27] * i_datab;    // Remaining high bits of acc_Q * x

// Discard 14 low bits and prepend 3 zeros to make a 32-bit result
assign low_term = {3'b000, product_lo[42:14]};

// Restore the high part's position and apply scaling: 27 - 14 = 13
assign high_term = product_hi << 13;

// Combine the two shifted products
assign o_res = low_term + high_term;

endmodule

/*******************************************************************************************/

// The one shared coefficient adder in the Horner datapath
module shared_addr32p16 (
    input [31:0] i_dataa,
    input [15:0] i_datab,
    output [31:0] o_res
);

// Append 11 zeros to convert the coefficient from Q2.14 to Q7.25
// Prepend 5 zeros to make the coefficient 32 bits wide
assign o_res = i_dataa + {5'b00000, i_datab, 11'b00000000000};

endmodule

/*******************************************************************************************/
