module i2c_sync_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1;
    logic       s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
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
    typedef enum logic [3:0] {
        IDLE,
        ADDR,
        ADDR_ACK,
        ADDR_ACK2,
        RX,
        RX_ACK,
        RX_ACK2,
        TX,
        TX_REL,
        TX_ACK,
        TX_NEXT
    } state_t;

    state_t state;

    logic scl_f;
    logic sda_f;
    logic scl_q;
    logic sda_q;

    logic       start_ev;
    logic       stop_ev;
    logic       scl_rise;
    logic       scl_fall;

    logic [7:0] sh;
    logic [2:0] bcnt;
    logic [7:0] ptr;
    logic       ptr_pending;
    logic [7:0] byte_in;
    logic [7:0] rd_val;

    i2c_sync_filt u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_sync_filt u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
        end
    end

    always_comb begin
        start_ev = scl_f && sda_q && !sda_f;
        stop_ev  = scl_f && !sda_q && sda_f;
        scl_rise = scl_f && !scl_q;
        scl_fall = !scl_f && scl_q;
        byte_in  = {sh[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= IDLE;
            sda_o       <= 1'b1;
            sh          <= 8'h00;
            bcnt        <= 3'd0;
            ptr         <= 8'h00;
            ptr_pending <= 1'b0;
            reg0_o      <= 8'h00;
            reg1_o      <= 8'h00;
            reg2_o      <= 8'h00;
            reg3_o      <= 8'h00;
        end else if (start_ev) begin
            state <= ADDR;
            bcnt  <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // ignore everything until the next START
                end

                ADDR: begin
                    if (scl_rise) begin
                        sh <= byte_in;
                        if (bcnt == 3'd7) begin
                            state <= ADDR_ACK;
                            bcnt  <= 3'd0;
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                ADDR_ACK: begin
                    if (scl_fall) begin
                        sda_o <= ~(sh[7:1] == 7'h3C);
                        state <= ADDR_ACK2;
                    end
                end

                ADDR_ACK2: begin
                    if (scl_fall) begin
                        if (sh[7:1] == 7'h3C) begin
                            bcnt <= 3'd0;
                            if (sh[0]) begin
                                state <= TX;
                                sda_o <= rd_val[7];
                                sh    <= {rd_val[6:0], 1'b0};
                            end else begin
                                state       <= RX;
                                sda_o       <= 1'b1;
                                ptr_pending <= 1'b1;
                            end
                        end else begin
                            state <= IDLE;
                            sda_o <= 1'b1;
                        end
                    end
                end

                RX: begin
                    if (scl_rise) begin
                        sh <= byte_in;
                        if (bcnt == 3'd7) begin
                            state <= RX_ACK;
                            bcnt  <= 3'd0;
                            if (ptr_pending) begin
                                ptr         <= byte_in;
                                ptr_pending <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= byte_in;
                                    8'd1: reg1_o <= byte_in;
                                    8'd2: reg2_o <= byte_in;
                                    8'd3: reg3_o <= byte_in;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end
                end

                RX_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= RX_ACK2;
                    end
                end

                RX_ACK2: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= RX;
                    end
                end

                TX: begin
                    if (scl_rise) begin
                        if (bcnt == 3'd7) begin
                            state <= TX_REL;
                            bcnt  <= 3'd0;
                            ptr   <= ptr + 8'd1;
                        end else begin
                            bcnt <= bcnt + 3'd1;
                        end
                    end else if (scl_fall) begin
                        sda_o <= sh[7];
                        sh    <= {sh[6:0], 1'b0};
                    end
                end

                TX_REL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= TX_ACK;
                    end
                end

                TX_ACK: begin
                    if (scl_rise) begin
                        if (sda_f) state <= IDLE;
                        else       state <= TX_NEXT;
                    end
                end

                TX_NEXT: begin
                    if (scl_fall) begin
                        state <= TX;
                        bcnt  <= 3'd0;
                        sda_o <= rd_val[7];
                        sh    <= {rd_val[6:0], 1'b0};
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
