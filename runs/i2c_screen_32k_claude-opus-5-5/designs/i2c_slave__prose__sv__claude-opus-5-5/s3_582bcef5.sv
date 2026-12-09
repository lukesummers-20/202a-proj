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

    localparam logic [6:0] DEV_ADDR = 7'h3C;
    localparam int         FILT_N   = 7;

    // ---------------- synchronizers + glitch filters ----------------
    logic [1:0] scl_sync, sda_sync;
    logic       scl_f, sda_f, scl_q, sda_q;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync <= 2'b11;
            sda_sync <= 2'b11;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_q    <= 1'b1;
            sda_q    <= 1'b1;
            scl_cnt  <= '0;
            sda_cnt  <= '0;
        end else begin
            scl_sync <= {scl_sync[0], scl};
            sda_sync <= {sda_sync[0], sda_i};
            scl_q    <= scl_f;
            sda_q    <= sda_f;

            if (scl_sync[1] == scl_f) begin
                scl_cnt <= '0;
            end else if (scl_cnt == 3'(FILT_N - 1)) begin
                scl_cnt <= '0;
                scl_f   <= scl_sync[1];
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_sync[1] == sda_f) begin
                sda_cnt <= '0;
            end else if (sda_cnt == 3'(FILT_N - 1)) begin
                sda_cnt <= '0;
                sda_f   <= sda_sync[1];
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    logic scl_rise, scl_fall, start_det, stop_det;
    always_comb begin
        scl_rise  =  scl_f & ~scl_q;
        scl_fall  = ~scl_f &  scl_q;
        start_det =  scl_f &  scl_q &  sda_q & ~sda_f;
        stop_det  =  scl_f &  scl_q & ~sda_q &  sda_f;
    end

    // ---------------- protocol state machine ----------------
    typedef enum logic [2:0] {S_IDLE, S_RX, S_RX_ACK, S_TX, S_TX_ACK} state_t;
    typedef enum logic [1:0] {PH_ADDR, PH_PTR, PH_DATA} phase_t;

    state_t     state;
    phase_t     phase;
    logic       rw;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       mack;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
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
        if (rst) begin
            state  <= S_IDLE;
            phase  <= PH_ADDR;
            rw     <= 1'b0;
            bitcnt <= '0;
            shreg  <= '0;
            ptr    <= '0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= '0;
            reg1_o <= '0;
            reg2_o <= '0;
            reg3_o <= '0;
        end else if (start_det) begin
            state  <= S_RX;
            phase  <= PH_ADDR;
            rw     <= 1'b0;
            bitcnt <= '0;
            sda_o  <= 1'b1;
        end else if (stop_det) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        case (phase)
                            PH_ADDR: begin
                                if (shreg[7:1] == DEV_ADDR) begin
                                    rw    <= shreg[0];
                                    phase <= PH_PTR;
                                    sda_o <= 1'b0;
                                    state <= S_RX_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                            PH_PTR: begin
                                ptr   <= shreg;
                                phase <= PH_DATA;
                                sda_o <= 1'b0;
                                state <= S_RX_ACK;
                            end
                            default: begin
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_RX_ACK;
                            end
                        endcase
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o  <= rd_data[7];
                            shreg  <= {rd_data[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= '0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TX_ACK;
                        end else begin
                            sda_o  <= shreg[7];
                            shreg  <= {shreg[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;
                    end else if (scl_fall) begin
                        if (mack) begin
                            sda_o  <= rd_data[7];
                            shreg  <= {rd_data[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
