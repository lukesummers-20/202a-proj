module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic in_i,
    output logic out_o
);
    // Accepts a change on in_i only after it has differed from out_o for
    // 5 consecutive clk cycles, so pulses of 4 cycles or fewer are ignored.
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            out_o <= 1'b1;
            cnt   <= 3'd0;
        end else if (in_i == out_o) begin
            cnt <= 3'd0;
        end else if (cnt == 3'd4) begin
            out_o <= in_i;
            cnt   <= 3'd0;
        end else begin
            cnt <= cnt + 3'd1;
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_RX,       // receiving a byte (bits sampled on scl rising edges)
        S_ACKRX,    // 8 bits received; drive acknowledge at next scl falling edge
        S_ACKHOLD,  // acknowledge held; release (or start read) at next scl falling edge
        S_TX,       // transmitting a byte
        S_TXACK,    // byte sent; release and sample master's acknowledge
        S_IGN       // not addressed / NACKed / idle: ignore bus until START
    } st_t;

    typedef enum logic [1:0] {
        K_ADDR,     // next byte is an address byte
        K_PTR,      // next byte is the pointer byte of a write transfer
        K_DATA      // next byte is data of a write transfer
    } kind_t;

    st_t          st;
    kind_t        kind;
    logic         rw;
    logic [2:0]   bitcnt;
    logic [7:0]   shreg;
    logic [7:0]   txsh;
    logic [7:0]   ptr;
    logic [7:0]   rdmux;
    logic [7:0]   r0, r1, r2, r3;

    logic scl_f, sda_f;
    logic scl_q, sda_q;
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    logic start_c, stop_c;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .in_i(scl),   .out_o(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .in_i(sda_i), .out_o(sda_f));

    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        sda_rise = sda_f & ~sda_q;
        sda_fall = ~sda_f & sda_q;
        start_c  = sda_fall & scl_f;
        stop_c   = sda_rise & scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rdmux = r0;
            8'd1:    rdmux = r1;
            8'd2:    rdmux = r2;
            8'd3:    rdmux = r3;
            8'd4:    rdmux = reg4_i;
            8'd5:    rdmux = reg5_i;
            8'd6:    rdmux = reg6_i;
            8'd7:    rdmux = reg7_i;
            default: rdmux = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        scl_q <= scl_f;
        sda_q <= sda_f;

        if (rst) begin
            st     <= S_IGN;
            kind   <= K_ADDR;
            rw     <= 1'b0;
            bitcnt <= 3'd0;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            ptr    <= 8'h00;
            sda_o  <= 1'b1;
            r0     <= 8'h00;
            r1     <= 8'h00;
            r2     <= 8'h00;
            r3     <= 8'h00;
        end else if (start_c) begin
            st     <= S_RX;
            kind   <= K_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            st    <= S_IGN;
            sda_o <= 1'b1;
        end else begin
            case (st)
                S_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            st     <= S_ACKRX;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_ACKRX: begin
                    if (scl_fall) begin
                        if (kind == K_ADDR) begin
                            if (shreg[7:1] == 7'h3C) begin
                                rw    <= shreg[0];
                                kind  <= K_PTR;
                                sda_o <= 1'b0;
                                if (shreg[0]) begin
                                    txsh <= rdmux;
                                    ptr  <= ptr + 8'd1;
                                end
                                st <= S_ACKHOLD;
                            end else begin
                                sda_o <= 1'b1;
                                st    <= S_IGN;
                            end
                        end else if (kind == K_PTR) begin
                            ptr   <= shreg;
                            kind  <= K_DATA;
                            sda_o <= 1'b0;
                            st    <= S_ACKHOLD;
                        end else begin
                            case (ptr)
                                8'd0: r0 <= shreg;
                                8'd1: r1 <= shreg;
                                8'd2: r2 <= shreg;
                                8'd3: r3 <= shreg;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                            st    <= S_ACKHOLD;
                        end
                    end
                end

                S_ACKHOLD: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (rw) begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            st    <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            st    <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                    if (scl_rise) begin
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            st     <= S_TXACK;
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                    end
                    if (scl_rise) begin
                        if (sda_f == 1'b0) begin
                            txsh   <= rdmux;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            st     <= S_TX;
                        end else begin
                            st <= S_IGN;
                        end
                    end
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    st <= S_IGN;
                end
            endcase
        end
    end

endmodule
