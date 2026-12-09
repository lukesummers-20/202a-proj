module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       m;
    logic       s;
    logic [2:0] c;

    always_ff @(posedge clk) begin
        if (rst) begin
            m <= 1'b1;
            s <= 1'b1;
            q <= 1'b1;
            c <= 3'd0;
        end else begin
            m <= d;
            s <= m;
            if (s != q) begin
                if (c == 3'd4) begin
                    q <= s;
                    c <= 3'd0;
                end else begin
                    c <= c + 3'd1;
                end
            end else begin
                c <= 3'd0;
            end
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
        ST_IDLE,
        ST_RXBYTE,
        ST_RXACK1,
        ST_RXACK2,
        ST_TX,
        ST_TXACK,
        ST_TXNEXT
    } state_t;

    typedef enum logic [1:0] {
        PH_ADDR,
        PH_PTR,
        PH_DATA
    } phase_t;

    state_t       state;
    phase_t       phase;
    logic         rw;
    logic [3:0]   bitcnt;
    logic [7:0]   shreg;
    logic [7:0]   pointer;
    logic         scl_f;
    logic         sda_f;
    logic         scl_prev;
    logic         sda_prev;
    logic [7:0]   rd_data;
    logic         scl_rise;
    logic         scl_fall;
    logic         start_ev;
    logic         stop_ev;

    // Filtered input lines
    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    // Edge events (one clk cycle wide)
    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        start_ev = sda_prev & ~sda_f & scl_f;
        stop_ev  = ~sda_prev & sda_f & scl_f;
    end

    // Register read mux
    always_comb begin
        case (pointer)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_prev <= scl_f;
        sda_prev <= sda_f;

        if (rst) begin
            state   <= ST_IDLE;
            phase   <= PH_ADDR;
            rw      <= 1'b0;
            bitcnt  <= 4'd0;
            shreg   <= 8'd0;
            pointer <= 8'd0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else if (start_ev) begin
            state  <= ST_RXBYTE;
            phase  <= PH_ADDR;
            bitcnt <= 4'd0;
        end else if (stop_ev) begin
            state <= ST_IDLE;
        end else begin
            case (state)
                ST_IDLE: begin
                    // ignore the bus until the next START
                end

                ST_RXBYTE: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        if (bitcnt == 4'd7) begin
                            bitcnt <= 4'd0;
                            state  <= ST_RXACK1;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                ST_RXACK1: begin
                    if (scl_fall) begin
                        case (phase)
                            PH_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shreg[0];
                                    phase <= PH_PTR;
                                    state <= ST_RXACK2;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= ST_IDLE;
                                end
                            end
                            PH_PTR: begin
                                sda_o   <= 1'b0;
                                pointer <= shreg;
                                phase   <= PH_DATA;
                                state   <= ST_RXACK2;
                            end
                            default: begin // PH_DATA
                                sda_o <= 1'b0;
                                case (pointer)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                pointer <= pointer + 8'd1;
                                state   <= ST_RXACK2;
                            end
                        endcase
                    end
                end

                ST_RXACK2: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o   <= rd_data[7];
                            shreg   <= {rd_data[6:0], 1'b0};
                            bitcnt  <= 4'd1;
                            pointer <= pointer + 8'd1;
                            state   <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_RXBYTE;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt < 4'd8) begin
                            sda_o  <= shreg[7];
                            shreg  <= {shreg[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= ST_TXACK;
                        end
                    end
                end

                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            // master did not acknowledge: stop sending
                            state <= ST_IDLE;
                        end else begin
                            state <= ST_TXNEXT;
                        end
                    end
                end

                ST_TXNEXT: begin
                    if (scl_fall) begin
                        sda_o   <= rd_data[7];
                        shreg   <= {rd_data[6:0], 1'b0};
                        bitcnt  <= 4'd1;
                        pointer <= pointer + 8'd1;
                        state   <= ST_TX;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
