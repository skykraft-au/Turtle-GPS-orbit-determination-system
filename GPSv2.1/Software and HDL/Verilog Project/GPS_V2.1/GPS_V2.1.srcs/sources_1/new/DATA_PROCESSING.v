`timescale 1ns / 1ps

//////////////////////////////////////////////////////////////////////////////////
//
// Company: Skykraft
// Engineer: Dino Colling
//
// Create Date: 17.11.2026 12:00:00
//
// Module Name: DATA_PROCESSING
// Project Name: Turtle GPS
//
// Description:
//
// Converts the two-bit ADC I and Q samples to signed values, mixes them
// with the DDS complex local oscillator, decimates the real and imaginary
// mixer outputs using separate CIC filters, and then passes both full-
// precision CIC outputs through a two-parallel-path FIR.
//
// Signal widths:
//
// Mixer outputs:
//     Signed 6-bit
//
// CIC inputs:
//     Signed 6-bit values in byte-aligned 8-bit AXI fields
//
// CIC outputs:
//     Signed 15-bit values in byte-aligned 16-bit AXI fields
//
// FIR inputs:
//     Two parallel signed 15-bit paths
//     Each path occupies a byte-aligned 16-bit AXI field
//     Total FIR input TDATA width is 32 bits
//
// FIR outputs:
//     Two parallel 1-bit paths
//     Each path occupies one byte in the 16-bit output TDATA bus
//
//////////////////////////////////////////////////////////////////////////////////

module DATA_PROCESSING(

    input wire ADC_Tick,

    input wire I0,
    input wire I1,
    input wire Q0,
    input wire Q1,

    output wire [1:0] Data

);


    //--------------------------------------------------------------------------
    // DDS signals
    //--------------------------------------------------------------------------

    wire [15:0] DDS_data;
    wire DDS_valid;


    //--------------------------------------------------------------------------
    // ADC and DDS mixer registers
    //--------------------------------------------------------------------------

    reg signed [2:0] ar_reg             = 3'sd0;
    reg signed [2:0] ai_reg             = 3'sd0;

    reg signed [1:0] br_reg             = 2'sd0;
    reg signed [1:0] bi_reg             = 2'sd0;


    //--------------------------------------------------------------------------
    // Six-bit signed complex mixer outputs
    //--------------------------------------------------------------------------

    wire signed [5:0] r_in;
    wire signed [5:0] i_in;


    //--------------------------------------------------------------------------
    // CIC input signals
    //
    // The CIC input data width is six bits.
    //
    // The Xilinx AXI interface pads each six-bit value to eight bits:
    //
    //     bits [5:0] = signed six-bit sample
    //     bits [7:6] = alignment padding
    //--------------------------------------------------------------------------

    reg [7:0]   CIC_I_data_in_reg   = 8'h00;
    reg [7:0]   CIC_Q_data_in_reg   = 8'h00;

    wire        CIC_I_data_in_ready;
    wire        CIC_Q_data_in_ready;

    wire        CIC_data_in_valid;


    //--------------------------------------------------------------------------
    // CIC output signals
    //
    // The CIC output data width is 15 bits.
    //
    // The Xilinx AXI interface pads each 15-bit output to 16 bits:
    //
    //     bits [14:0] = signed 15-bit CIC output
    //     bit  [15]   = alignment padding
    //--------------------------------------------------------------------------

    wire [15:0] CIC_I_data_out;
    wire [15:0] CIC_Q_data_out;

    wire CIC_I_data_out_valid;
    wire CIC_Q_data_out_valid;


    //--------------------------------------------------------------------------
    // Explicit signed representations of the CIC outputs
    //
    // These are not numerically altered. They preserve the entire signed
    // 15-bit CIC output, including its sign bit at bit 14.
    //--------------------------------------------------------------------------

    wire signed [14:0] CIC_I_data_signed;
    wire signed [14:0] CIC_Q_data_signed;


    //--------------------------------------------------------------------------
    // FIR signals
    //
    // The FIR has two parallel paths, each with a signed 15-bit input.
    //
    // FIR_data_in layout:
    //
    //     bit  [31]   = path 1 alignment padding
    //     bits [30:16] = real/I signed 15-bit CIC output
    //
    //     bit  [15]   = path 0 alignment padding
    //     bits [14:0] = imaginary/Q signed 15-bit CIC output
    //
    // The FIR performs no further decimation.
    //--------------------------------------------------------------------------

    wire [31:0] FIR_data_in;
    wire [15:0] FIR_data_out;

    wire FIR_data_in_ready;
    wire FIR_data_in_valid;
    wire FIR_data_out_valid;


    //--------------------------------------------------------------------------
    // Final one-bit I/Q output register
    //--------------------------------------------------------------------------

    reg [1:0]   data_out    = 2'b00;


    //--------------------------------------------------------------------------
    // DDS generator
    //--------------------------------------------------------------------------

    DDS_Gen DDS_GENERATOR (

        .aclk(ADC_Tick),

        .m_axis_data_tdata(DDS_data),
        .m_axis_data_tvalid(DDS_valid)

    );


    //--------------------------------------------------------------------------
    // Real/I CIC decimator
    //--------------------------------------------------------------------------

    CIC_Filter_IData CIC_FILTER_I (

        .aclk(ADC_Tick),

        .s_axis_data_tdata(CIC_I_data_in_reg),
        .s_axis_data_tready(CIC_I_data_in_ready),
        .s_axis_data_tvalid(CIC_data_in_valid),

        .m_axis_data_tdata(CIC_I_data_out),
        .m_axis_data_tvalid(CIC_I_data_out_valid)

    );


    //--------------------------------------------------------------------------
    // Imaginary/Q CIC decimator
    //--------------------------------------------------------------------------

    CIC_Filter_QData CIC_FILTER_Q (

        .aclk(ADC_Tick),

        .s_axis_data_tdata(CIC_Q_data_in_reg),
        .s_axis_data_tready(CIC_Q_data_in_ready),
        .s_axis_data_tvalid(CIC_data_in_valid),

        .m_axis_data_tdata(CIC_Q_data_out),
        .m_axis_data_tvalid(CIC_Q_data_out_valid)

    );


    //--------------------------------------------------------------------------
    // Two-parallel-path FIR
    //
    // The regenerated FIR must have:
    //
    //     Input width:       15 bits
    //     Number of paths:   2
    //     Number of channels: 1
    //     Decimation:        1
    //
    // Its input TDATA bus should therefore be 32 bits wide.
    //
    // Its output remains two byte-aligned one-bit paths, giving a
    // 16-bit output TDATA bus.
    //--------------------------------------------------------------------------

    FIR_Cleanup_filter FIR_FILTER (

        .aclk(ADC_Tick),

        .s_axis_data_tdata(FIR_data_in),
        .s_axis_data_tready(FIR_data_in_ready),
        .s_axis_data_tvalid(FIR_data_in_valid),

        .m_axis_data_tdata(FIR_data_out),
        .m_axis_data_tvalid(FIR_data_out_valid)

    );


    //--------------------------------------------------------------------------
    // Main falling-edge processing
    //--------------------------------------------------------------------------

    always @(negedge ADC_Tick)
    begin

        //----------------------------------------------------------------------
        // Decode the two-bit ADC I sample
        //----------------------------------------------------------------------

        case ({I1, I0})
            2'b00: ar_reg <= -3'sd1;
            2'b01: ar_reg <= -3'sd3;
            2'b10: ar_reg <=  3'sd1;
            2'b11: ar_reg <=  3'sd3;
        endcase


        //----------------------------------------------------------------------
        // Decode the two-bit ADC Q sample
        //----------------------------------------------------------------------

        case ({Q1, Q0})
            2'b00: ai_reg <= -3'sd1;
            2'b01: ai_reg <= -3'sd3;
            2'b10: ai_reg <=  3'sd1;
            2'b11: ai_reg <=  3'sd3;
        endcase


        //----------------------------------------------------------------------
        // Convert the DDS outputs to signed one-bit LO values
        //----------------------------------------------------------------------

        br_reg <= (DDS_data[15]) ? 2'sd1 : -2'sd1;
        bi_reg <= (DDS_data[7])  ? 2'sd1 : -2'sd1;


        //----------------------------------------------------------------------
        // Load both CIC input registers together.
        //
        // Both CICs must accept corresponding I and Q samples simultaneously
        // so their decimation phases remain aligned.
        //
        // Bits [5:0] contain the signed mixer result.
        // Bits [7:6] are byte-alignment padding and are ignored by the IP.
        //----------------------------------------------------------------------

        if (
            (CIC_I_data_in_ready == 1'b1) &&
            (CIC_Q_data_in_ready == 1'b1)
        )
        begin

            CIC_I_data_in_reg <= {
                2'b00,
                r_in
            };

            CIC_Q_data_in_reg <= {
                2'b00,
                i_in
            };

        end


        //----------------------------------------------------------------------
        // Capture the FIR one-bit outputs.
        //
        // Path 0 occupies the lower byte:
        //     FIR_data_out[0]
        //
        // Path 1 occupies the upper byte:
        //     FIR_data_out[8]
        //
        // This preserves the same output mapping as the previous FIR design:
        //
        //     Data[1] = real/I
        //     Data[0] = imaginary/Q
        //----------------------------------------------------------------------

        if (FIR_data_out_valid == 1'b1)
        begin

            data_out <= {
                FIR_data_out[8],
                FIR_data_out[0]
            };

        end

    end


    //--------------------------------------------------------------------------
    // Complex mixer
    //
    // The mixer sign convention is retained from the existing implementation.
    //--------------------------------------------------------------------------

    assign r_in =
        (ar_reg * br_reg) +
        (ai_reg * bi_reg);

    assign i_in =
        (ar_reg * bi_reg) -
        (ai_reg * br_reg);


    //--------------------------------------------------------------------------
    // CIC input valid
    //
    // Both CICs receive exactly the same valid signal. This keeps their
    // decimation counters and output timing synchronized.
    //--------------------------------------------------------------------------

    assign CIC_data_in_valid = DDS_valid;


    //--------------------------------------------------------------------------
    // Interpret the valid 15-bit CIC output fields as signed values.
    //
    // The AXI padding bit at bit 15 is intentionally excluded.
    //--------------------------------------------------------------------------

    assign CIC_I_data_signed =
        $signed(CIC_I_data_out[14:0]);

    assign CIC_Q_data_signed =
        $signed(CIC_Q_data_out[14:0]);


    //--------------------------------------------------------------------------
    // Pack the full-precision CIC outputs into the two FIR paths.
    //
    // Upper 16-bit field:
    //
    //     FIR_data_in[31]    = padding
    //     FIR_data_in[30:16] = real/I signed 15-bit sample
    //
    // Lower 16-bit field:
    //
    //     FIR_data_in[15]   = padding
    //     FIR_data_in[14:0] = imaginary/Q signed 15-bit sample
    //
    // The CIC outputs are not divided by 512 here. The full 15-bit result is
    // retained so that fractional information is not destroyed before the FIR.
    //--------------------------------------------------------------------------

    assign FIR_data_in = {
        1'b0,
        CIC_I_data_signed,
        1'b0,
        CIC_Q_data_signed
    };


    //--------------------------------------------------------------------------
    // FIR input valid
    //
    // The FIR receives a new complex sample only when both CIC filters have
    // produced their corresponding decimated outputs.
    //
    // With identical CIC configurations and synchronized inputs, these two
    // valid signals should always assert on the same clock cycle.
    //--------------------------------------------------------------------------

    assign FIR_data_in_valid =
        CIC_I_data_out_valid &&
        CIC_Q_data_out_valid;


    //--------------------------------------------------------------------------
    // Final output
    //--------------------------------------------------------------------------

    assign Data = data_out;


endmodule